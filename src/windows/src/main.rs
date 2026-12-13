#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

#[cfg(windows)]
mod diagram_worker;
mod gui_shell;

#[cfg(windows)]
mod win32;

use clap::Parser as ClapParser;
use mdvu_core::{
    get_base_url_for_file, get_katex_js, get_mermaid_js, get_plantuml_js, navigator,
    render_markdown_body, render_markdown_full_options, DiagramCache, MarkdownDialect,
    NavigationHistory, RenderedDocument, ZoomPolicy,
};
use notify::{RecommendedWatcher, RecursiveMode, Watcher};
use serde::{Deserialize, Serialize};
use std::fs;
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{channel, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use tao::{
    dpi::LogicalSize,
    event::{ElementState, Event as TaoEvent, MouseButton, WindowEvent},
    event_loop::{ControlFlow, EventLoop, EventLoopBuilder},
    keyboard::{KeyCode, ModifiersState},
    window::{Theme, WindowBuilder},
};
use wry::WebViewBuilder;

#[derive(ClapParser, Debug)]
#[command(name = "mdvu")]
#[command(
    about = "Ultra-fast native Markdown viewer & headless renderer",
    version = env!("CARGO_PKG_VERSION"),
    long_about = None
)]
struct Args {
    /// Input Markdown file, diagram file or folder (reads Markdown from stdin with "-" or no path in export mode)
    #[arg(value_name = "PATH")]
    input: Option<PathBuf>,

    /// Write output to file instead of launching GUI (headless mode)
    #[arg(short, long, value_name = "OUTPUT")]
    output: Option<PathBuf>,

    /// Force render HTML to stdout instead of launching GUI (headless mode)
    #[arg(long)]
    stdout: bool,

    /// Print Table of Contents (JSON) to stdout and exit
    #[arg(long)]
    toc: bool,

    /// Document title override
    #[arg(long)]
    title: Option<String>,

    /// Markdown dialect: auto, generic, obsidian, mkdocs, docusaurus, gfm, commonmark, hugo
    #[arg(short, long, default_value = "auto")]
    dialect: String,

    /// Color theme: light, dark, system
    #[arg(short = 't', visible_short_alias = 'T', long, default_value = "system")]
    theme: String,

    /// Enable full-width view (removes article max-width)
    #[arg(long)]
    full_width: bool,

    /// Show diagram source for Mermaid, ZenUML, PlantUML and Graphviz
    #[arg(long)]
    no_mermaid: bool,

    /// Embed the offline diagram and math engines needed by the exported HTML
    #[arg(short, long)]
    standalone: bool,

    /// Show file navigator / vault sidebar on startup
    #[arg(long)]
    navigator: bool,

    /// Run internal rendering benchmark on target file and print throughput
    #[arg(long, requires = "input")]
    benchmark: bool,
}

impl Args {
    fn is_headless(&self) -> bool {
        self.output.is_some()
            || self.stdout
            || self.toc
            || self.benchmark
            || self.input.as_ref().map(|p| p.to_string_lossy()) == Some("-".into())
    }
}

#[cfg(windows)]
fn attach_console() {
    use std::os::windows::io::IntoRawHandle;
    use windows_sys::Win32::Foundation::{HANDLE, INVALID_HANDLE_VALUE};
    use windows_sys::Win32::Storage::FileSystem::{GetFileType, FILE_TYPE_UNKNOWN};
    use windows_sys::Win32::System::Console::{
        AttachConsole, GetStdHandle, SetStdHandle, ATTACH_PARENT_PROCESS, STD_ERROR_HANDLE,
        STD_INPUT_HANDLE, STD_OUTPUT_HANDLE,
    };

    unsafe fn is_valid_handle(h: HANDLE) -> bool {
        !h.is_null() && h != INVALID_HANDLE_VALUE && GetFileType(h) != FILE_TYPE_UNKNOWN
    }

    unsafe {
        let orig_out = GetStdHandle(STD_OUTPUT_HANDLE);
        let orig_err = GetStdHandle(STD_ERROR_HANDLE);
        let orig_in = GetStdHandle(STD_INPUT_HANDLE);

        let has_out = is_valid_handle(orig_out);
        let has_err = is_valid_handle(orig_err);
        let has_in = is_valid_handle(orig_in);

        if has_out && has_err && has_in {
            return;
        }

        if AttachConsole(ATTACH_PARENT_PROCESS) != 0 {
            if has_out {
                SetStdHandle(STD_OUTPUT_HANDLE, orig_out);
            } else if !is_valid_handle(GetStdHandle(STD_OUTPUT_HANDLE)) {
                if let Ok(file) = fs::OpenOptions::new().write(true).open("CONOUT$") {
                    SetStdHandle(STD_OUTPUT_HANDLE, file.into_raw_handle() as _);
                }
            }

            if has_err {
                SetStdHandle(STD_ERROR_HANDLE, orig_err);
            } else if !is_valid_handle(GetStdHandle(STD_ERROR_HANDLE)) {
                if let Ok(file) = fs::OpenOptions::new().write(true).open("CONOUT$") {
                    SetStdHandle(STD_ERROR_HANDLE, file.into_raw_handle() as _);
                }
            }

            if has_in {
                SetStdHandle(STD_INPUT_HANDLE, orig_in);
            } else if !is_valid_handle(GetStdHandle(STD_INPUT_HANDLE)) {
                if let Ok(file) = fs::File::open("CONIN$") {
                    SetStdHandle(STD_INPUT_HANDLE, file.into_raw_handle() as _);
                }
            }
        }
    }
}

#[cfg(not(windows))]
fn attach_console() {}

fn open_external_url(url: &str) {
    if !mdvu_core::navigator::is_external_url(url) {
        return;
    }
    #[cfg(windows)]
    unsafe {
        win32::open_url_in_browser(url);
    }
    #[cfg(target_os = "macos")]
    {
        let _ = std::process::Command::new("open").arg(url).spawn();
    }
    #[cfg(all(not(windows), not(target_os = "macos")))]
    {
        let _ = std::process::Command::new("xdg-open").arg(url).spawn();
    }
}

// Resolve symlinks so a new export is published in the target directory.
fn resolve_export_target(mut output: PathBuf) -> io::Result<PathBuf> {
    for _ in 0..40 {
        match fs::symlink_metadata(&output) {
            Ok(metadata) if metadata.file_type().is_symlink() => {
                match dunce::canonicalize(&output) {
                    Ok(target) => return Ok(target),
                    Err(error) if error.kind() == io::ErrorKind::NotFound => {
                        // A dangling link can still name a file to create.
                        let parent = output
                            .parent()
                            .filter(|p| !p.as_os_str().is_empty())
                            .unwrap_or(Path::new("."));
                        output = dunce::canonicalize(parent)?.join(fs::read_link(&output)?);
                    }
                    Err(error) => return Err(error),
                }
            }
            Ok(_) => return Ok(output),
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(output),
            Err(error) => return Err(error),
        }
    }
    Err(io::Error::other("too many symbolic links in output path"))
}

fn export_html(output: PathBuf, input: Option<fs::File>, html: &[u8]) -> io::Result<()> {
    #[cfg(windows)]
    use std::os::windows::fs::OpenOptionsExt;
    #[cfg(windows)]
    use windows_sys::Win32::Storage::FileSystem::FILE_SHARE_READ;

    let output = resolve_export_target(output)?;
    let parent = output
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    fs::create_dir_all(parent)?;

    let mut options = fs::OpenOptions::new();
    options.write(true);
    #[cfg(windows)]
    options.share_mode(FILE_SHARE_READ);

    match options.open(&output) {
        Ok(file) => {
            // Keep the existing file's Windows security descriptor. Check the
            // opened file before writing, including hard links to the source.
            let mut destination = same_file::Handle::from_file(file)?;
            if let Some(input) = input {
                if same_file::Handle::from_file(input)? == destination {
                    return Err(io::Error::other(
                        "output would overwrite the input document",
                    ));
                }
            }
            let file = destination.as_file_mut();
            file.write_all(html)?;
            file.set_len(html.len() as u64)
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            let mut temp = tempfile::NamedTempFile::new_in(parent)?;
            temp.write_all(html)?;
            // A file created concurrently may have its own access controls.
            // Dropping the persist error also cleans up the temporary file.
            temp.persist_noclobber(output)
                .map(|_| ())
                .map_err(|failure| failure.error)
        }
        Err(error) => Err(error),
    }
}

fn run_headless(args: Args) -> Result<(), Box<dyn std::error::Error>> {
    let (content, base_url, input_file) = match args.input {
        Some(ref path) if path.to_string_lossy() != "-" => {
            let mut file = fs::File::open(path)?;
            let mut s = String::new();
            file.read_to_string(&mut s)?;
            let url = get_base_url_for_file(path);
            let content = match navigator::prepare_document_source(path, &s) {
                std::borrow::Cow::Borrowed(_) => s,
                std::borrow::Cow::Owned(wrapped) => wrapped,
            };
            (content, url, args.output.is_some().then_some(file))
        }
        _ => {
            let mut buf = String::new();
            io::stdin().read_to_string(&mut buf)?;
            (buf, None, None)
        }
    };

    let clean_dialect = args.dialect.trim().to_ascii_lowercase();
    let is_explicit = clean_dialect != "auto" && clean_dialect != "automatic";
    let dialect = MarkdownDialect::from_str_name(&args.dialect).unwrap_or(MarkdownDialect::Generic);

    if args.benchmark {
        let size_bytes = content.len();
        let size_mb = size_bytes as f64 / 1_048_576.0;

        let enable_diagrams =
            !args.no_mermaid && std::env::var("MDVU_BENCHMARK_MERMAID").is_ok_and(|v| v == "1");

        // Warmup run
        if std::env::var("MDVU_BENCHMARK_WARMUP").as_deref() != Ok("0") {
            let _ =
                render_markdown_body(&content, dialect, is_explicit, &args.theme, enable_diagrams);
        }

        let runs = std::env::var("MDVU_BENCHMARK_RUNS")
            .ok()
            .and_then(|s| s.parse::<usize>().ok())
            .unwrap_or(5)
            .max(1);

        let mut samples = Vec::with_capacity(runs);
        for _ in 0..runs {
            let start = Instant::now();
            let _ =
                render_markdown_body(&content, dialect, is_explicit, &args.theme, enable_diagrams);
            samples.push(start.elapsed().as_secs_f64() * 1000.0);
        }

        samples.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let median = samples[samples.len() / 2];
        let min = samples.first().copied().unwrap_or(0.0);
        let max = samples.last().copied().unwrap_or(0.0);
        let throughput = if median > 0.0 {
            size_mb / (median / 1000.0)
        } else {
            0.0
        };

        let file_name = args
            .input
            .as_ref()
            .and_then(|p| p.file_name())
            .map(|f| f.to_string_lossy().to_string())
            .unwrap_or_else(|| "stdin".to_string());
        println!(
            "{size_mb:7.2} MB  median {median:8.2} ms (min {min:6.2} ms, max {max:6.2} ms)  {throughput:8.1} MB/s  [{file_name}]"
        );
        let _ = io::stdout().flush();
        return Ok(());
    }

    if args.toc {
        let entries = mdvu_core::markdown_toc(&content, dialect, is_explicit);
        let mut out = io::stdout().lock();
        serde_json::to_writer_pretty(&mut out, &entries)?;
        writeln!(out)?;
        return Ok(());
    }

    let (html, _) = render_markdown_full_options(
        &content,
        args.title.as_deref(),
        dialect,
        is_explicit,
        &args.theme,
        args.full_width,
        base_url.as_deref(),
        args.standalone,
        !args.no_mermaid,
    );

    match args.output {
        Some(out_path) => export_html(out_path, input_file, html.as_bytes())?,
        None => {
            io::stdout().write_all(html.as_bytes())?;
            let _ = io::stdout().flush();
        }
    }

    Ok(())
}

#[derive(Debug)]
pub enum UserEvent {
    ShellReady,
    DiagramRequest(String),
    DiagramCancel,
    DiagramMessage(String),
    DiagramRuntimeReady(String, String, Result<&'static str, &'static str>),
    FileChanged,
    OpenFile(PathBuf),
    OpenFileWithFragment(PathBuf, Option<String>, Option<u64>),
    OpenRelativePath(PathBuf, Option<String>),
    OpenFolder(PathBuf),
    OpenExternal(String),
    TriggerOpenFile,
    TriggerOpenFolder,
    ToggleTOC,
    ToggleNav,
    ToggleFullWidth,
    SetDialectAuto,
    SetDialect(MarkdownDialect),
    SetTheme(String),
    ZoomIn,
    ZoomOut,
    ZoomReset,
    SetZoom(String),
    ToggleFullscreen,
    GoBack,
    GoForward,
    Find,
    FindNext,
    FindPrev,
    EditUndo,
    EditRedo,
    EditCut,
    EditCopy,
    EditPaste,
    EditSelectAll,
    ShowAbout,
    OpenRepo,
    Exit,
    DocumentReady(Box<PreparedDocument>),
    FolderReady(u64, PathBuf, Vec<navigator::VaultItem>, Option<PathBuf>),
    NavigatorReady(PathBuf, Vec<navigator::VaultItem>),
    SmokeResult(String),
    ArticleReady(String),
    UiTestResult(String),
    SystemThemeChanged(bool),
    RuntimeReady(&'static str, Result<&'static str, &'static str>),
}

#[derive(Deserialize)]
struct RelativeLink {
    path: PathBuf,
    fragment: Option<String>,
}

#[derive(Deserialize)]
struct DiagramCacheMsg {
    key: String,
    svg: String,
}

fn cache_diagram_async(entry: DiagramCacheMsg) {
    static WRITER: std::sync::OnceLock<std::sync::mpsc::SyncSender<DiagramCacheMsg>> =
        std::sync::OnceLock::new();
    let writer = WRITER.get_or_init(|| {
        let (sender, receiver) = std::sync::mpsc::sync_channel::<DiagramCacheMsg>(2);
        std::thread::spawn(move || {
            for entry in receiver {
                DiagramCache::global().write(&entry.key, &entry.svg);
            }
        });
        sender
    });
    // A full optional cache queue drops this write, never blocks the UI or grows.
    let _ = writer.try_send(entry);
}

#[derive(Debug)]
pub struct PreparedDocument {
    generation: u64,
    path: PathBuf,
    preserve_scroll: bool,
    title: String,
    base: Option<String>,
    doc: RenderedDocument,
    dialect: MarkdownDialect,
    vault: Option<(PathBuf, Vec<navigator::VaultItem>)>,
}
struct RenderRequest {
    generation: u64,
    path: PathBuf,
    preserve_scroll: bool,
    dialect: MarkdownDialect,
    explicit: bool,
    theme: String,
    diagrams: bool,
    scan_root: Option<PathBuf>,
}
struct AppState {
    render_sender: Option<std::sync::mpsc::Sender<RenderRequest>>,
    generation: u64,
    system_dark: bool,
    current_file: Option<PathBuf>,
    history_open_pending: bool,
    history_navigation: bool,
    history_truncate_from: Option<usize>,
    vault_root: Option<PathBuf>,
    vault_items: Vec<navigator::VaultItem>,
    navigator_loading: bool,
    current_title: String,
    zoom_level: f64,
    last_toggle: Instant,
    dialect: MarkdownDialect,
    effective_dialect: MarkdownDialect,
    is_dialect_explicit: bool,
    enable_diagrams: bool,
    theme: String,
    full_width: bool,
    is_toc_visible: bool,
    is_nav_visible: bool,
    history: NavigationHistory<(PathBuf, Option<String>)>,
    katex_injected: bool,
    mermaid_injected: bool,
    plantuml_injected: bool,
}

impl AppState {
    fn accepts_generation(&self, expected: Option<u64>) -> bool {
        expected.is_none_or(|generation| generation == self.generation)
    }

    fn apply_folder_scan(
        &mut self,
        generation: u64,
        root: &Path,
        items: Vec<navigator::VaultItem>,
    ) -> bool {
        if !self.accepts_generation(Some(generation)) || self.vault_root.as_deref() != Some(root) {
            return false;
        }
        self.vault_items = items;
        true
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct DocumentUpdate<'a> {
    generation: u64,
    body_html: &'a str,
    vault_name: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    vault_items: Option<&'a [navigator::VaultItem]>,
    current_path: &'a str,
    base_url: &'a str,
    can_back: bool,
    can_fwd: bool,
    preserve_scroll: bool,
    fragment: Option<&'a str>,
    history_index: Option<usize>,
    history_navigation: bool,
    history_truncate_from: Option<usize>,
}

impl AppState {
    fn record_document(&mut self, path: PathBuf, fragment: Option<String>) {
        let entry = (path.clone(), fragment);
        if self.history.current() != Some(&entry) {
            self.history.record(entry);
            if let Some(index) = self.history.current_index() {
                // A stale render can skip an intermediate branch. Invalidate
                // all replaced positions when the next document is displayed.
                self.history_truncate_from = Some(
                    self.history_truncate_from
                        .map_or(index, |from| from.min(index)),
                );
            }
        }
        self.current_file = Some(path);
        self.history_open_pending = true;
        self.history_navigation = false;
    }

    fn finish_history_update(&mut self) {
        self.history_open_pending = false;
        self.history_navigation = false;
        self.history_truncate_from = None;
    }

    fn document_update<'a>(
        &'a self,
        body: &'a str,
        path: &'a str,
        base: &'a str,
        preserve_scroll: bool,
    ) -> DocumentUpdate<'a> {
        let history_index = self
            .current_file
            .as_ref()
            .and_then(|_| self.history.current_index());
        let preserve_scroll = preserve_scroll && !self.history_open_pending;
        DocumentUpdate {
            generation: self.generation,
            body_html: body,
            vault_name: self
                .vault_root
                .as_ref()
                .and_then(|root| root.file_name()?.to_str())
                .unwrap_or("Workspace"),
            vault_items: Some(&self.vault_items),
            current_path: path,
            base_url: base,
            can_back: self.history.can_go_back(),
            can_fwd: self.history.can_go_forward(),
            preserve_scroll,
            history_index,
            history_navigation: self.history_navigation,
            history_truncate_from: self.history_truncate_from,
            fragment: if !preserve_scroll && history_index.is_some() {
                self.history
                    .current()
                    .and_then(|(_, fragment)| fragment.as_deref())
            } else {
                None
            },
        }
    }
}

impl DocumentUpdate<'_> {
    fn send(&self, webview: &wry::WebView) {
        // Serialize borrowed data directly into one WebView script. The DOM
        // computes the actual heading list, including raw HTML headings.
        let mut script = Vec::with_capacity(self.body_html.len() + 512);
        script.extend_from_slice(b"window.__mdvuUpdateDocument?.(");
        if serde_json::to_writer(&mut script, self).is_ok() {
            script.extend_from_slice(b");");
            if let Ok(js) = std::str::from_utf8(&script) {
                let _ = webview.evaluate_script(js);
            }
        }
    }
}

fn show_folder_without_document(
    webview: &wry::WebView,
    window: &tao::window::Window,
    st: &mut AppState,
) {
    st.history_open_pending = false;
    st.history_navigation = false;
    st.current_title = "mdvu".into();
    window.set_title(&st.current_title);
    st.document_update(
        "<p>Choose a Markdown or diagram file from the navigator.</p>",
        "",
        "",
        false,
    )
    .send(webview);
    st.finish_history_update();
}

fn watch_target(watcher: &mut RecommendedWatcher, target: &Path) {
    if let Some(parent) = target.parent() {
        if parent.exists() {
            let _ = watcher.watch(parent, RecursiveMode::NonRecursive);
            return;
        }
    }
    let _ = watcher.watch(target, RecursiveMode::NonRecursive);
}

fn unwatch_target(watcher: &mut RecommendedWatcher, target: &Path) {
    if let Some(parent) = target.parent() {
        let _ = watcher.unwatch(parent);
    }
    let _ = watcher.unwatch(target);
}

fn render_body_for_state(
    path: &Path,
    st: &AppState,
) -> (String, Option<String>, RenderedDocument, MarkdownDialect) {
    read_document(
        path,
        st.dialect,
        st.is_dialect_explicit,
        &st.theme,
        st.enable_diagrams,
    )
}
fn read_document(
    path: &Path,
    dialect: MarkdownDialect,
    explicit: bool,
    theme: &str,
    diagrams: bool,
) -> (String, Option<String>, RenderedDocument, MarkdownDialect) {
    let read_result = fs::read_to_string(path);
    let source = match &read_result {
        Ok(source) => navigator::prepare_document_source(path, source),
        Err(e) => format!(
            "# Error Opening Document\n\nFailed to read `{}`: {e}",
            path.display()
        )
        .into(),
    };
    let base_url = get_base_url_for_file(path);
    let (doc, effective_dialect) =
        render_markdown_body(&source, dialect, explicit, theme, diagrams);
    let title = doc
        .title
        .clone()
        .or_else(|| path.file_name().map(|f| f.to_string_lossy().to_string()))
        .unwrap_or_else(|| "mdvu".to_string());
    let window_title = format!("{title} — mdvu");
    (window_title, base_url, doc, effective_dialect)
}

fn build_gui_page(
    file_path: Option<&Path>,
    st: &mut AppState,
) -> (String, String, Option<RenderedDocument>) {
    if let Some(path) = file_path {
        let (window_title, base_url, doc, effective_dialect) = render_body_for_state(path, st);
        st.effective_dialect = effective_dialect;

        let raw_html = mdvu_core::make_html_selective(
            &doc.body,
            &window_title,
            &st.theme,
            st.full_width,
            base_url.as_deref(),
            false,
            false,
            false,
        );

        let vault_name = st
            .vault_root
            .as_ref()
            .and_then(|r| r.file_name())
            .map(|f| f.to_string_lossy().to_string())
            .unwrap_or_else(|| "Workspace".to_string());

        let cur_path_str = path.to_string_lossy().replace('\\', "/");

        let full_gui_html = gui_shell::build_gui_html(
            &raw_html,
            &doc.toc,
            &vault_name,
            &st.vault_items,
            Some(&cur_path_str),
            st.is_toc_visible,
            st.is_nav_visible,
            st.full_width,
            st.zoom_level,
            st.history.can_go_back(),
            st.history.can_go_forward(),
        );

        (full_gui_html, window_title, Some(doc))
    } else {
        let empty_article = r#"<div class="empty">
            <h1>mdvu</h1>
            <p style="color:var(--muted);font-size:1.12rem;margin:12px 0 24px;">Ultra-fast native Markdown &amp; Mermaid viewer</p>
            <div style="display:flex;gap:12px;justify-content:center;flex-wrap:wrap;">
                <button id="mdvu-open-btn" style="padding:10px 22px;background:var(--accent);color:#fff;border:none;border-radius:8px;font-size:0.96rem;font-weight:600;cursor:pointer;">Open Markdown File (Ctrl+O)</button>
                <button id="mdvu-open-folder-btn" style="padding:10px 22px;background:var(--soft);color:var(--fg);border:1px solid var(--line);border-radius:8px;font-size:0.96rem;font-weight:600;cursor:pointer;">Open Folder / Vault (Ctrl+Shift+O)</button>
            </div>
            <p style="color:var(--muted);font-size:0.86rem;margin-top:18px;">or drag and drop a file or folder anywhere into this window</p>
        </div>"#;

        let base_html = mdvu_core::make_html_selective(
            empty_article,
            "mdvu",
            &st.theme,
            st.full_width,
            None,
            false,
            false,
            false,
        );

        let vault_name = st
            .vault_root
            .as_ref()
            .and_then(|r| r.file_name())
            .map(|f| f.to_string_lossy().to_string())
            .unwrap_or_else(|| "Workspace".to_string());

        let full_gui_html = gui_shell::build_gui_html(
            &base_html,
            &[],
            &vault_name,
            &st.vault_items,
            None,
            st.is_toc_visible,
            st.is_nav_visible,
            st.full_width,
            st.zoom_level,
            st.history.can_go_back(),
            st.history.can_go_forward(),
        );

        (full_gui_html, "mdvu".to_string(), None)
    }
}

/// Injects KaTeX, Mermaid, or PlantUML JS runtimes on demand into the active WebView
/// only when the document requires them and they have not yet been injected.
fn inject_needed_runtimes(
    doc: &RenderedDocument,
    webview: &wry::WebView,
    st: &mut AppState,
    proxy: &tao::event_loop::EventLoopProxy<UserEvent>,
) {
    let needs_math = doc.has_math;
    let needs_mermaid = st.enable_diagrams && doc.has_mermaid && !cfg!(windows);
    let needs_plantuml = st.enable_diagrams && doc.has_plantuml && !cfg!(windows);

    for (needed, injected, name, getter) in [
        (
            needs_math,
            &mut st.katex_injected,
            "katex",
            get_katex_js as fn() -> Result<&'static str, &'static str>,
        ),
        (
            needs_mermaid,
            &mut st.mermaid_injected,
            "mermaid",
            get_mermaid_js as fn() -> Result<&'static str, &'static str>,
        ),
        (
            needs_plantuml,
            &mut st.plantuml_injected,
            "plantuml",
            get_plantuml_js as fn() -> Result<&'static str, &'static str>,
        ),
    ] {
        if needed && !*injected {
            *injected = true;
            let proxy = proxy.clone();
            std::thread::spawn(move || {
                let _ = proxy.send_event(UserEvent::RuntimeReady(name, getter()));
            });
        }
    }

    if needs_math || needs_mermaid || needs_plantuml {
        let _ = webview
            .evaluate_script("window.__mdvuRenderMath?.(); window.__mdvuRenderDiagrams?.();");
    }
}

/// Updates the active document inside the WebView in-place without destroying the GUI shell or reloading JS engines.
fn update_webview_document(
    webview: &wry::WebView,
    window: &tao::window::Window,
    st: &mut AppState,
    path: &Path,
    preserve_scroll: bool,
) {
    st.generation += 1;
    if !st
        .vault_root
        .as_ref()
        .is_some_and(|root| path.starts_with(root))
    {
        st.vault_root = Some(navigator::find_vault_root(path));
        st.vault_items.clear();
    }
    let scan_root = if st.is_nav_visible && st.vault_items.is_empty() {
        st.vault_root.clone()
    } else {
        None
    };
    if let Some(sender) = &st.render_sender {
        let _ = sender.send(RenderRequest {
            generation: st.generation,
            path: path.to_path_buf(),
            preserve_scroll,
            dialect: st.dialect,
            explicit: st.is_dialect_explicit,
            theme: if st.theme == "system" {
                if st.system_dark { "dark" } else { "light" }.to_string()
            } else {
                st.theme.clone()
            },
            diagrams: st.enable_diagrams,
            scan_root,
        });
    }
    let _ = (webview, window);
}
fn apply_document(
    webview: &wry::WebView,
    window: &tao::window::Window,
    st: &mut AppState,
    ready: PreparedDocument,
    proxy: &tao::event_loop::EventLoopProxy<UserEvent>,
) {
    if ready.generation != st.generation || st.current_file.as_ref() != Some(&ready.path) {
        return;
    }
    let PreparedDocument {
        path,
        preserve_scroll,
        title: window_title,
        base: base_url,
        doc,
        dialect: effective_dialect,
        vault,
        ..
    } = ready;
    let scanned = vault.is_some();
    if let Some((root, items)) = vault {
        if st.vault_root.as_ref() == Some(&root) {
            st.vault_items = items;
        }
    }

    st.effective_dialect = effective_dialect;
    window.set_title(&window_title);
    st.current_title = window_title;

    let path = path.to_string_lossy().replace('\\', "/");
    let mut payload = st.document_update(
        &doc.body,
        &path,
        base_url.as_deref().unwrap_or_default(),
        preserve_scroll,
    );
    if payload.preserve_scroll && !scanned {
        payload.vault_items = None;
    }
    payload.send(webview);
    st.finish_history_update();
    inject_needed_runtimes(&doc, webview, st, proxy);
}

#[cfg(windows)]
fn sync_win32_menu(hwnd: windows_sys::Win32::Foundation::HWND, st: &AppState) {
    unsafe {
        win32::update_menu_state(
            hwnd,
            st.effective_dialect,
            st.is_dialect_explicit,
            &st.theme,
            st.full_width,
            st.is_toc_visible,
            st.is_nav_visible,
            st.history.can_go_back(),
            st.history.can_go_forward(),
        );
    }
}

#[cfg(windows)]
fn find_latest_webview2_dir(base: &Path) -> Option<PathBuf> {
    fs::read_dir(base)
        .ok()?
        .flatten()
        .filter_map(|entry| {
            let version = entry
                .file_name()
                .to_str()?
                .split('.')
                .map(str::parse::<u32>)
                .collect::<Result<Vec<_>, _>>()
                .ok()?;
            let path = entry.path();
            (version.len() == 4
                && [
                    "msedgewebview2.exe",
                    "msedge.exe",
                    "EmbeddedBrowserWebView.dll",
                ]
                .iter()
                .any(|name| path.join(name).is_file()))
            .then_some((version, path))
        })
        .max_by(|(a, _), (b, _)| a.cmp(b))
        .map(|(_, path)| path)
}

fn get_webview2_user_data_dir() -> PathBuf {
    if let Ok(custom) = std::env::var("WEBVIEW2_USER_DATA_FOLDER") {
        if !custom.trim().is_empty() {
            let p = PathBuf::from(custom.trim());
            let _ = fs::create_dir_all(&p);
            return p;
        }
    }

    let base = if let Ok(local_app_data) = std::env::var("LOCALAPPDATA") {
        PathBuf::from(local_app_data)
    } else if let Ok(user_profile) = std::env::var("USERPROFILE") {
        PathBuf::from(user_profile).join("AppData").join("Local")
    } else {
        std::env::temp_dir()
    };

    let dir = base.join("MDVu").join("WebView2");
    let _ = fs::create_dir_all(&dir);
    dir
}

#[cfg(windows)]
fn ensure_webview2_runtime_env() {
    // A different site keeps the DOM-bound engines off the reading renderer's
    // thread while retaining the shared browser/GPU process and data folder.
    let isolation = "--isolate-origins=http://mdvu-diagram.localhost --disable-background-timer-throttling --disable-renderer-backgrounding";
    let arguments = std::env::var("WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS").unwrap_or_default();
    if !arguments.contains("--isolate-origins=http://mdvu-diagram.localhost") {
        std::env::set_var(
            "WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS",
            format!("{arguments} {isolation}"),
        );
    }
    // 1. Mandatory user data folder configuration:
    // When mdvu is installed in C:\Program Files\MDVu, default UDF creation (<exe_dir>\<exe>.WebView2)
    // fails with E_ACCESSDENIED (0x80070005) for standard users. We redirect UDF to %LOCALAPPDATA%\MDVu\WebView2.
    let user_data = get_webview2_user_data_dir();
    std::env::set_var("WEBVIEW2_USER_DATA_FOLDER", &user_data);

    // 2. Discover WebView2 browser executable folder if not already explicitly configured
    if std::env::var_os("WEBVIEW2_BROWSER_EXECUTABLE_FOLDER").is_none() {
        if let Ok(exe_path) = std::env::current_exe() {
            if let Some(parent) = exe_path.parent() {
                for candidate in ["webview2", "runtime"] {
                    let dir = parent.join(candidate);
                    if dir.join("msedgewebview2.exe").exists() {
                        std::env::set_var("WEBVIEW2_BROWSER_EXECUTABLE_FOLDER", dir);
                        return;
                    }
                }
            }
        }

        if let Ok(userprofile) = std::env::var("USERPROFILE") {
            let scoop_wv2 = PathBuf::from(&userprofile).join("scoop\\apps\\webview2\\current");
            if scoop_wv2.join("msedgewebview2.exe").exists() {
                std::env::set_var("WEBVIEW2_BROWSER_EXECUTABLE_FOLDER", scoop_wv2);
                return;
            }
        }

        let global_scoop = PathBuf::from(r"C:\ProgramData\scoop\apps\webview2\current");
        if global_scoop.join("msedgewebview2.exe").exists() {
            std::env::set_var("WEBVIEW2_BROWSER_EXECUTABLE_FOLDER", global_scoop);
            return;
        }

        // Check per-user EdgeWebView
        if let Ok(localappdata) = std::env::var("LOCALAPPDATA") {
            let edge_wv = PathBuf::from(localappdata).join(r"Microsoft\EdgeWebView\Application");
            if let Some(dir) = find_latest_webview2_dir(&edge_wv) {
                std::env::set_var("WEBVIEW2_BROWSER_EXECUTABLE_FOLDER", dir);
                return;
            }
        }

        // Check system-wide Evergreen WebView2 Runtime in Program Files (x86) and Program Files
        let pf_candidates = [
            std::env::var("ProgramFiles(x86)").ok(),
            std::env::var("ProgramFiles").ok(),
            Some(r"C:\Program Files (x86)".to_string()),
            Some(r"C:\Program Files".to_string()),
        ];

        for pf in pf_candidates.into_iter().flatten() {
            let edge_wv = PathBuf::from(&pf).join(r"Microsoft\EdgeWebView\Application");
            if let Some(dir) = find_latest_webview2_dir(&edge_wv) {
                std::env::set_var("WEBVIEW2_BROWSER_EXECUTABLE_FOLDER", dir);
                return;
            }
        }

        // Fallback: Check Microsoft Edge browser (Stable, Beta, Dev, Canary)
        for pf in [
            std::env::var("ProgramFiles(x86)").ok(),
            std::env::var("ProgramFiles").ok(),
            Some(r"C:\Program Files (x86)".to_string()),
            Some(r"C:\Program Files".to_string()),
        ]
        .into_iter()
        .flatten()
        {
            for edge_channel in [
                r"Microsoft\Edge\Application",
                r"Microsoft\Edge Dev\Application",
                r"Microsoft\Edge Beta\Application",
                r"Microsoft\Edge Canary\Application",
            ] {
                let edge_app = PathBuf::from(&pf).join(edge_channel);
                if let Some(dir) = find_latest_webview2_dir(&edge_app) {
                    std::env::set_var("WEBVIEW2_BROWSER_EXECUTABLE_FOLDER", dir);
                    return;
                }
            }
        }
    }
}

#[cfg(not(windows))]
fn ensure_webview2_runtime_env() {}

fn preferred_window_theme(theme: &str) -> Option<Theme> {
    match theme.trim().to_ascii_lowercase().as_str() {
        "light" => Some(Theme::Light),
        "dark" => Some(Theme::Dark),
        _ => None,
    }
}

fn run_gui(args: Args) -> Result<(), Box<dyn std::error::Error>> {
    let startup = Instant::now();
    let metrics_file = std::env::var_os("MDVU_METRICS_FILE").map(PathBuf::from);
    let gui_smoke = std::env::var_os("MDVU_GUI_SMOKE").is_some();
    let ui_script =
        std::env::var_os("MDVU_UI_SCRIPT").and_then(|path| fs::read_to_string(path).ok());
    let ui_result = std::env::var_os("MDVU_UI_RESULT_FILE").map(PathBuf::from);
    let startup_folder = args.input.as_ref().filter(|path| path.is_dir()).cloned();
    let clean_dialect = args.dialect.trim().to_ascii_lowercase();
    let is_dialect_explicit = clean_dialect != "auto" && clean_dialect != "automatic";
    let dialect = MarkdownDialect::from_str_name(&args.dialect).unwrap_or(MarkdownDialect::Generic);
    let theme = args.theme.trim().to_ascii_lowercase();
    let full_width = args.full_width;
    let nav_requested = args.navigator;
    let enable_diagrams = !args.no_mermaid;

    let (initial_file, initial_vault_root, initial_vault_items, is_nav_visible) = match args.input {
        Some(ref p) if p.is_dir() => {
            let root = dunce::canonicalize(p).unwrap_or_else(|_| p.clone());
            let items = Vec::new();
            let first_md = None;
            (first_md, Some(root), items, true)
        }
        Some(ref p) if p.exists() => {
            let file = dunce::canonicalize(p).unwrap_or_else(|_| p.clone());
            let root = navigator::find_vault_root(&file);
            let items = Vec::new();
            (Some(file), Some(root), items, nav_requested)
        }
        _ => (None, None, Vec::new(), nav_requested),
    };

    let mut history = NavigationHistory::new();
    if let Some(ref f) = initial_file {
        history.record((f.clone(), None));
    }

    let state = Arc::new(Mutex::new(AppState {
        render_sender: None,
        generation: 0,
        system_dark: false,
        current_file: initial_file.clone(),
        history_open_pending: initial_file.is_some(),
        history_navigation: false,
        history_truncate_from: None,
        vault_root: initial_vault_root,
        vault_items: initial_vault_items,
        navigator_loading: false,
        current_title: "mdvu".to_string(),
        zoom_level: ZoomPolicy::DEFAULT_ZOOM,
        last_toggle: Instant::now() - Duration::from_secs(1),
        dialect,
        effective_dialect: dialect,
        is_dialect_explicit,
        enable_diagrams,
        theme,
        full_width,
        is_toc_visible: initial_file.is_some(),
        is_nav_visible,
        history,
        katex_injected: false,
        mermaid_injected: false,
        plantuml_injected: false,
    }));

    let (initial_html, initial_title) = {
        let mut st = state.lock().unwrap();
        let (html, title, _) = build_gui_page(None, &mut st);
        st.current_title = title.clone();
        (html, title)
    };

    let event_loop: EventLoop<UserEvent> = EventLoopBuilder::<UserEvent>::with_user_event().build();
    let proxy = event_loop.create_proxy();
    let (render_tx, render_rx) = channel::<RenderRequest>();
    state.lock().unwrap().render_sender = Some(render_tx);
    let render_proxy = proxy.clone();
    std::thread::spawn(move || {
        while let Ok(mut request) = render_rx.recv() {
            for newer in render_rx.try_iter() {
                request = newer;
            }
            let (title, base, doc, dialect) = read_document(
                &request.path,
                request.dialect,
                request.explicit,
                &request.theme,
                request.diagrams,
            );
            let vault = request.scan_root.map(|root| {
                let items = navigator::scan_directory_tree(&root, 6);
                (root, items)
            });
            let _ = render_proxy.send_event(UserEvent::DocumentReady(Box::new(PreparedDocument {
                generation: request.generation,
                path: request.path,
                preserve_scroll: request.preserve_scroll,
                title,
                base,
                doc,
                dialect,
                vault,
            })));
        }
    });

    let window = WindowBuilder::new()
        .with_title(&initial_title)
        .with_theme(preferred_window_theme(&state.lock().unwrap().theme))
        .with_inner_size(LogicalSize::new(1120.0, 800.0))
        .with_min_inner_size(LogicalSize::new(460.0, 360.0))
        .build(&event_loop)?;

    #[cfg(windows)]
    let hwnd = {
        use tao::platform::windows::WindowExtWindows;
        use windows_sys::Win32::UI::WindowsAndMessaging::{
            DrawMenuBar, SetForegroundWindow, ShowWindow, SW_SHOWNORMAL,
        };
        let h = window.hwnd() as windows_sys::Win32::Foundation::HWND;
        unsafe {
            let st = state.lock().unwrap();
            win32::apply_window_icon(h);
            win32::create_main_menu(
                h,
                st.effective_dialect,
                st.is_dialect_explicit,
                &st.theme,
                st.full_width,
                st.is_toc_visible,
                st.is_nav_visible,
                st.history.can_go_back(),
                st.history.can_go_forward(),
            );
            win32::attach_menu_subclass(h, proxy.clone());
            DrawMenuBar(h);
            ShowWindow(h, SW_SHOWNORMAL);
            SetForegroundWindow(h);
        }
        h
    };

    let proxy_ipc = proxy.clone();
    let proxy_nav = proxy.clone();
    let user_data_dir = get_webview2_user_data_dir();
    let shell_path = user_data_dir.join(format!("shell-{}.html", std::process::id()));
    fs::write(&shell_path, &initial_html)?;
    let shell_url = url::Url::from_file_path(&shell_path)
        .map_err(|_| "Invalid shell file path")?
        .to_string();
    let allowed_shell_url = shell_url.clone();
    let web_context = Box::leak(Box::new(wry::WebContext::new(Some(user_data_dir))));
    let handle_message = move |msg: &str| {
        if let Some(json) = msg.strip_prefix("diagram_render:") {
            let _ = proxy_ipc.send_event(UserEvent::DiagramRequest(json.to_owned()));
        } else if msg == "diagram_cancel" {
            let _ = proxy_ipc.send_event(UserEvent::DiagramCancel);
        } else if let Some(json) = msg.strip_prefix("ui_test:") {
            let _ = proxy_ipc.send_event(UserEvent::UiTestResult(json.to_string()));
        } else if let Some(json) = msg.strip_prefix("article_ready:") {
            let _ = proxy_ipc.send_event(UserEvent::ArticleReady(json.to_string()));
        } else if gui_smoke && msg.starts_with("smoke_result:") {
            let _ = proxy_ipc.send_event(UserEvent::SmokeResult(msg[13..].to_string()));
        } else if let Some(theme) = msg.strip_prefix("system_theme:") {
            let _ = proxy_ipc.send_event(UserEvent::SystemThemeChanged(theme == "dark"));
        } else if msg == "shell_ready" {
            let _ = proxy_ipc.send_event(UserEvent::ShellReady);
        } else if msg == "trigger_open_file" || msg == "open" {
            let _ = proxy_ipc.send_event(UserEvent::TriggerOpenFile);
        } else if msg == "trigger_open_folder" {
            let _ = proxy_ipc.send_event(UserEvent::TriggerOpenFolder);
        } else if let Some(path_str) = msg.strip_prefix("open_path:") {
            let p = PathBuf::from(path_str);
            let _ = proxy_ipc.send_event(UserEvent::OpenFile(p));
        } else if let Some(json) = msg.strip_prefix("open_rel_path:") {
            if let Ok(link) = serde_json::from_str::<RelativeLink>(json) {
                let _ = proxy_ipc.send_event(UserEvent::OpenRelativePath(link.path, link.fragment));
            }
        } else if let Some(ext_url) = msg.strip_prefix("open_external:") {
            let _ = proxy_ipc.send_event(UserEvent::OpenExternal(ext_url.to_string()));
        } else if let Some(cache_json) = msg.strip_prefix("cache_diagram:") {
            if let Ok(entry) = serde_json::from_str::<DiagramCacheMsg>(cache_json) {
                cache_diagram_async(entry);
            }
        } else if let Some(zoom_str) = msg.strip_prefix("set_zoom:") {
            let _ = proxy_ipc.send_event(UserEvent::SetZoom(zoom_str.to_string()));
        } else if msg == "go_back" {
            let _ = proxy_ipc.send_event(UserEvent::GoBack);
        } else if msg == "go_forward" {
            let _ = proxy_ipc.send_event(UserEvent::GoForward);
        } else if msg == "toggle_toc" {
            let _ = proxy_ipc.send_event(UserEvent::ToggleTOC);
        } else if msg == "toggle_nav" {
            let _ = proxy_ipc.send_event(UserEvent::ToggleNav);
        } else if msg == "toggle_full_width" {
            let _ = proxy_ipc.send_event(UserEvent::ToggleFullWidth);
        } else if msg == "zoom_in" {
            let _ = proxy_ipc.send_event(UserEvent::ZoomIn);
        } else if msg == "zoom_out" {
            let _ = proxy_ipc.send_event(UserEvent::ZoomOut);
        } else if msg == "zoom_reset" {
            let _ = proxy_ipc.send_event(UserEvent::ZoomReset);
        } else if msg == "reload" {
            let _ = proxy_ipc.send_event(UserEvent::FileChanged);
        } else if msg == "toggle_fullscreen" {
            let _ = proxy_ipc.send_event(UserEvent::ToggleFullscreen);
        } else if msg == "close_window" {
            let _ = proxy_ipc.send_event(UserEvent::Exit);
        }
    };
    let builder = WebViewBuilder::new_with_web_context(web_context)
        .with_hotkeys_zoom(false)
        .with_url(&shell_url)
        .with_navigation_handler(move |uri: String| {
            let lower = uri.to_ascii_lowercase();
            if uri == "about:srcdoc" || uri.split('#').next() == Some(allowed_shell_url.as_str()) {
                return true;
            }
            if lower.starts_with("http://")
                || lower.starts_with("https://")
                || lower.starts_with("mailto:")
            {
                let _ = proxy_nav.send_event(UserEvent::OpenExternal(uri));
                return false;
            }
            if lower.starts_with("file://") {
                if let Ok(url) = url::Url::parse(&uri) {
                    if let Ok(p) = url.to_file_path() {
                        if navigator::is_supported_document(&p) {
                            let _ = proxy_nav.send_event(UserEvent::OpenFileWithFragment(
                                p,
                                url.fragment().map(|s| s.to_string()),
                                None,
                            ));
                        }
                    }
                }
                return false;
            }
            false
        });
    #[cfg(not(windows))]
    let builder = builder.with_ipc_handler(move |request| handle_message(request.body()));
    let webview = match builder.with_devtools(cfg!(debug_assertions)).build(&window) {
        Ok(wv) => {
            window.set_visible(true);
            window.set_focus();
            wv
        }
        Err(err) => {
            #[cfg(windows)]
            unsafe {
                use windows_sys::Win32::UI::WindowsAndMessaging::{
                    MessageBoxW, IDYES, MB_ICONERROR, MB_YESNO,
                };
                let title = win32::to_wide_null("mdvu - WebView2 Runtime Required");
                let err_msg = err.to_string();
                let text = win32::to_wide_null(&format!(
                    "Microsoft Edge WebView2 Runtime is required to display Markdown documents in mdvu.\n\n\
                    Error details:\n{err_msg}\n\n\
                    Would you like to open the official Microsoft download page to install or update it now?"
                ));
                if MessageBoxW(hwnd, text.as_ptr(), title.as_ptr(), MB_YESNO | MB_ICONERROR)
                    == IDYES
                {
                    win32::open_url_in_browser("https://go.microsoft.com/fwlink/p/?LinkId=2124703");
                }
            }
            return Err(err.into());
        }
    };

    #[cfg(windows)]
    win32::attach_web_message_handler(&webview, &shell_url, handle_message)?;

    #[cfg(windows)]
    let mut diagram_worker = diagram_worker::DiagramWorker::default();

    // Setup file watcher with trailing-edge debounce (150ms) so multi-step saves never drop final writes
    let watcher_state = Arc::clone(&state);
    let mut watcher: Option<RecommendedWatcher> = {
        let proxy_clone = proxy.clone();
        let (tx, rx) = channel();
        match RecommendedWatcher::new(
            tx,
            notify::Config::default().with_poll_interval(Duration::from_millis(200)),
        ) {
            Ok(mut w) => {
                if let Some(ref path) = initial_file {
                    watch_target(&mut w, path);
                }

                std::thread::spawn(move || {
                    let mut deadline: Option<Instant> = None;
                    loop {
                        let timeout = match deadline {
                            Some(end) if Instant::now() >= end => {
                                deadline = None;
                                let _ = proxy_clone.send_event(UserEvent::FileChanged);
                                continue;
                            }
                            Some(end) => end.saturating_duration_since(Instant::now()),
                            None => Duration::from_secs(3600),
                        };
                        match rx.recv_timeout(timeout) {
                            Ok(Ok(event)) => {
                                if matches!(
                                    event.kind,
                                    notify::EventKind::Modify(_) | notify::EventKind::Create(_)
                                ) {
                                    let matched = if let Ok(st) = watcher_state.lock() {
                                        if let Some(ref cur) = st.current_file {
                                            let cur_name = cur.file_name();
                                            event.paths.is_empty()
                                                || event.paths.iter().any(|p| {
                                                    p == cur
                                                        || (cur_name.is_some()
                                                            && p.file_name() == cur_name)
                                                })
                                        } else {
                                            false
                                        }
                                    } else {
                                        true
                                    };
                                    if matched {
                                        deadline =
                                            Some(Instant::now() + Duration::from_millis(150));
                                    }
                                }
                            }
                            Ok(Err(_)) => {}
                            Err(RecvTimeoutError::Timeout) => continue,
                            Err(RecvTimeoutError::Disconnected) => break,
                        }
                    }
                });

                Some(w)
            }
            Err(err) => {
                eprintln!("Warning: Failed to initialize file watcher: {err}");
                None
            }
        }
    };

    let mut modifiers = ModifiersState::default();

    event_loop.run(move |event, _target, control_flow| {
        *control_flow = ControlFlow::Wait;

        match event {
            TaoEvent::UserEvent(user_event) => match user_event {
                UserEvent::DiagramRequest(json) => {
                    #[cfg(windows)]
                    if let Some(result) = diagram_worker.submit(&json, _target, web_context, &proxy) { let _ = webview.evaluate_script(&format!("window.__mdvuDiagramResult?.({result});void 0")); }
                    #[cfg(not(windows))] let _ = json;
                }
                UserEvent::DiagramCancel => { #[cfg(windows)] diagram_worker.cancel(); }
                UserEvent::DiagramMessage(json) => {
                    #[cfg(windows)]
                    if let Some(result) = diagram_worker.message(&json, &proxy) { let _ = webview.evaluate_script(&format!("window.__mdvuDiagramResult?.({result});void 0")); }
                    #[cfg(not(windows))] let _ = json;
                }
                UserEvent::DiagramRuntimeReady(session, id, source) => {
                    #[cfg(windows)]
                    if let Some(result) = diagram_worker.runtime_ready(&session, &id, source) { let _ = webview.evaluate_script(&format!("window.__mdvuDiagramResult?.({result});void 0")); }
                    #[cfg(not(windows))] let _ = (session, id, source);
                }
                UserEvent::ShellReady => {
                    #[cfg(windows)] diagram_worker.cancel();
                    let mut st = state.lock().unwrap();
                    st.katex_injected = false;
                    st.mermaid_injected = false;
                    st.plantuml_injected = false;
                    if let Some(folder) = &startup_folder { if st.current_file.is_none() { let _ = proxy.send_event(UserEvent::OpenFolder(folder.clone())); } }
                    if let Some(path) = st.current_file.clone() { update_webview_document(&webview, &window, &mut st, &path, false); }
                }
                UserEvent::UiTestResult(json) => {
                    if let Some(path) = &ui_result {
                        if let Ok(mut result) = serde_json::from_str::<serde_json::Value>(&json) {
                            #[cfg(windows)]
                            if result["idleProbe"] == true {
                                let released = !diagram_worker.has_renderer();
                                result["checks"]["rendererReleased"] = serde_json::json!(released);
                                let resizes = win32::audit_reader_resize(hwnd, &webview);
                                result["checks"]["readerResizesAfterRendererRelease"] = serde_json::json!(resizes);
                                if !released || !resizes { result["passed"] = serde_json::json!(false); }
                            }
                            result["allRenderedMs"] = serde_json::json!(startup.elapsed().as_secs_f64()*1000.0);
                            let _ = fs::write(path, result.to_string());
                        }
                    }
                }
                UserEvent::ArticleReady(json) => {
                    if let Some(path) = &metrics_file {
                        if let Ok(mut metrics) = serde_json::from_str::<serde_json::Value>(&json) {
                            if metrics["generation"].as_u64() == Some(state.lock().unwrap().generation) {
                                metrics["documentReadyMs"] = serde_json::json!(startup.elapsed().as_secs_f64()*1000.0);
                                let _ = fs::write(path, metrics.to_string());
                            }
                        }
                    }
                }
                UserEvent::SmokeResult(json) => {
                    attach_console();
                    let result: serde_json::Value = serde_json::from_str(&json).unwrap_or_default();
                    let passed = ["ready", "safe", "large", "image", "toc", "diagrams", "isolated"].iter().all(|key| result[key] == true);
                    println!("GUI smoke: {json}");
                    let _ = fs::remove_file(&shell_path);
                    *control_flow = ControlFlow::ExitWithCode(if passed { 0 } else { 1 });
                }
                UserEvent::SystemThemeChanged(dark) => {
                    let mut st = state.lock().unwrap();
                    let changed = st.system_dark != dark;
                    st.system_dark = dark;
                    if changed && st.theme == "system" {
                        if let Some(path) = st.current_file.clone() { update_webview_document(&webview, &window, &mut st, &path, true); }
                    }
                }
                UserEvent::DocumentReady(ready) => {
                    let mut st = state.lock().unwrap();
                    let current = ready.generation == st.generation;
                    apply_document(&webview, &window, &mut st, *ready, &proxy);
                    if current { if let Some(script) = &ui_script { let _ = webview.evaluate_script(script); } }
                    if gui_smoke && current {
                        let _ = webview.evaluate_script(r#"setTimeout(async()=>{window.__mdvuInitArticle();await window.__mdvuRenderDiagrams({all:true});window.ipc.postMessage('smoke_result:'+JSON.stringify({ready:typeof window.__mdvuUpdateDocument==='function',safe:window.auditExecuted!==true,large:document.querySelector('article').innerHTML.length>2097152,image:document.getElementById('smoke-img')?.naturalWidth>0,toc:document.getElementById('target-heading')!==null,diagrams:document.querySelectorAll('figure.diagram-rendered').length===2&&!document.querySelector('.diagram-error'),isolated:!window.mermaid&&!window.PlantUML}));},1000);"#);
                    }
                    #[cfg(windows)] sync_win32_menu(hwnd, &st);
                }
                UserEvent::RuntimeReady(name, result) => {
                    let mut st = state.lock().unwrap();
                    let success = result.ok().is_some_and(|js| webview.evaluate_script(js).is_ok());
                    if !success { match name { "katex" => st.katex_injected = false, "mermaid" => st.mermaid_injected = false, _ => st.plantuml_injected = false } }
                    let _ = webview.evaluate_script("window.__mdvuRenderMath?.(); window.__mdvuRenderDiagrams?.();");
                }
                UserEvent::NavigatorReady(root, items) => {
                    let mut st = state.lock().unwrap();
                    st.navigator_loading = false;
                    if st.vault_root.as_ref() != Some(&root) { return; }
                    st.vault_items = items;
                    if let Ok(json) = serde_json::to_string(&st.vault_items) {
                        let _ = webview.evaluate_script(&format!("window.__mdvuUpdateNavigator?.({json});"));
                    }
                }
                UserEvent::FolderReady(generation, root, items, first) => {
                    let mut st = state.lock().unwrap();
                    if !st.apply_folder_scan(generation, &root, items) { return; }
                    if first.is_none() {
                        show_folder_without_document(&webview, &window, &mut st);
                    }
                    drop(st);
                    // Keep the generation through the queued auto-selection too.
                    if let Some(path) = first { let _ = proxy.send_event(UserEvent::OpenFileWithFragment(path, None, Some(generation))); }
                }
                UserEvent::TriggerOpenFile => {
                    #[cfg(windows)]
                    if let Some(path) = win32::prompt_open_file() {
                        let _ = proxy.send_event(UserEvent::OpenFile(path));
                    }
                }
                UserEvent::TriggerOpenFolder => {
                    #[cfg(windows)]
                    if let Some(folder) = win32::prompt_open_folder() {
                        let _ = proxy.send_event(UserEvent::OpenFolder(folder));
                    }
                }
                UserEvent::OpenExternal(url) => {
                    open_external_url(&url);
                }
                UserEvent::OpenRelativePath(rel_path, fragment) => {
                    let resolved = {
                        let st = state.lock().unwrap();
                        st.current_file
                            .as_ref()
                            .and_then(|cur| cur.parent())
                            .map(|dir| dir.join(&rel_path))
                            .or_else(|| st.vault_root.as_ref().map(|root| root.join(&rel_path)))
                    };
                    if let Some(p) = resolved {
                        let _ = proxy.send_event(UserEvent::OpenFileWithFragment(p, fragment, None));
                    }
                }
                UserEvent::OpenFolder(folder) => {
                    let mut st = state.lock().unwrap();
                    let canonical = dunce::canonicalize(&folder).unwrap_or(folder);
                    if let Some(ref mut w) = watcher { if let Some(old) = &st.current_file { unwatch_target(w, old); } }
                    st.generation += 1;
                    let generation = st.generation;
                    st.current_file = None;
                    st.vault_items.clear();
                    st.vault_root = Some(canonical.clone());
                    st.is_nav_visible = true;
                    let _ = webview.evaluate_script("window.__mdvuToggleNavSidebar?.(true);");
                    let proxy = proxy.clone();
                    std::thread::spawn(move || {
                        let items = navigator::scan_directory_tree(&canonical, 6);
                        let first = navigator::find_first_markdown(&canonical);
                        let _ = proxy.send_event(UserEvent::FolderReady(generation, canonical, items, first));
                    });
                }

                UserEvent::FileChanged => {
                    let mut st = state.lock().unwrap();
                    if let Some(path) = st.current_file.clone() {
                        update_webview_document(&webview, &window, &mut st, &path, true);
                        #[cfg(windows)]
                        sync_win32_menu(hwnd, &st);
                    }
                }
                UserEvent::OpenFile(new_path) => {
                    let _ = proxy.send_event(UserEvent::OpenFileWithFragment(new_path, None, None));
                }
                UserEvent::OpenFileWithFragment(new_path, fragment, generation) => {
                    let mut st = state.lock().unwrap();
                    if !st.accepts_generation(generation) { return; }
                    let automatic = generation.is_some();
                    let resolved = dunce::canonicalize(&new_path);
                    if automatic && !resolved.as_ref().is_ok_and(|target| {
                        st.vault_root.as_ref().is_some_and(|root| target.starts_with(root))
                    }) {
                        show_folder_without_document(&webview, &window, &mut st);
                        return;
                    }
                    let canonical = resolved.unwrap_or(new_path);

                    if let Some(ref mut w) = watcher {
                        if let Some(ref old_path) = st.current_file {
                            unwatch_target(w, old_path);
                        }
                        watch_target(w, &canonical);
                    }

                    let needs_scan = match st.vault_root {
                        Some(ref root) => !canonical.starts_with(root),
                        None => true,
                    };
                    if needs_scan {
                        let root = navigator::find_vault_root(&canonical);
                        st.vault_items.clear();
                        st.vault_root = Some(root);
                    }

                    let had_file = st.current_file.is_some();
                    st.record_document(canonical.clone(), fragment);

                    if !had_file && !st.is_toc_visible {
                        st.is_toc_visible = true;
                        let _ = webview.evaluate_script("window.__mdvuToggleTOCSidebar?.(true);");
                    }

                    update_webview_document(&webview, &window, &mut st, &canonical, false);

                    #[cfg(windows)]
                    sync_win32_menu(hwnd, &st);
                }
                UserEvent::GoBack => {
                    let mut st = state.lock().unwrap();
                    if let Some((prev, _)) = st.history.go_back().cloned() {
                        st.history_open_pending = true;
                        st.history_navigation = true;
                        if let Some(ref mut w) = watcher {
                            if let Some(ref old_path) = st.current_file {
                                unwatch_target(w, old_path);
                            }
                            watch_target(w, &prev);
                        }
                        st.current_file = Some(prev.clone());
                        update_webview_document(&webview, &window, &mut st, &prev, false);

                        #[cfg(windows)]
                        sync_win32_menu(hwnd, &st);
                    }
                }
                UserEvent::GoForward => {
                    let mut st = state.lock().unwrap();
                    if let Some((next, _)) = st.history.go_forward().cloned() {
                        st.history_open_pending = true;
                        st.history_navigation = true;
                        if let Some(ref mut w) = watcher {
                            if let Some(ref old_path) = st.current_file {
                                unwatch_target(w, old_path);
                            }
                            watch_target(w, &next);
                        }
                        st.current_file = Some(next.clone());
                        update_webview_document(&webview, &window, &mut st, &next, false);

                        #[cfg(windows)]
                        sync_win32_menu(hwnd, &st);
                    }
                }
                UserEvent::ToggleTOC => {
                    let mut st = state.lock().unwrap();
                    if st.last_toggle.elapsed() < Duration::from_millis(60) {
                        return;
                    }
                    st.last_toggle = Instant::now();
                    st.is_toc_visible = !st.is_toc_visible;
                    let vis = st.is_toc_visible;
                    let _ = webview.evaluate_script(&format!("window.__mdvuToggleTOCSidebar?.({vis});"));
                    #[cfg(windows)]
                    sync_win32_menu(hwnd, &st);
                }
                UserEvent::ToggleNav => {
                    let mut st = state.lock().unwrap();
                    if st.last_toggle.elapsed() < Duration::from_millis(60) {
                        return;
                    }
                    st.last_toggle = Instant::now();
                    st.is_nav_visible = !st.is_nav_visible;
                    if st.is_nav_visible && st.vault_items.is_empty() && !st.navigator_loading {
                        if let Some(root) = st.vault_root.clone() {
                            st.navigator_loading = true;
                            let proxy = proxy.clone();
                            std::thread::spawn(move || {
                                let items = navigator::scan_directory_tree(&root, 6);
                                let _ = proxy.send_event(UserEvent::NavigatorReady(root, items));
                            });
                        }
                    }
                    let vis = st.is_nav_visible;
                    let _ = webview.evaluate_script(&format!("window.__mdvuToggleNavSidebar?.({vis});"));
                    #[cfg(windows)]
                    sync_win32_menu(hwnd, &st);
                }
                UserEvent::ToggleFullWidth => {
                    let mut st = state.lock().unwrap();
                    if st.last_toggle.elapsed() < Duration::from_millis(60) {
                        return;
                    }
                    st.last_toggle = Instant::now();
                    st.full_width = !st.full_width;
                    let fw = st.full_width;
                    let _ = webview.evaluate_script(&format!("window.__mdvuToggleFullWidth?.({fw});"));
                    #[cfg(windows)]
                    sync_win32_menu(hwnd, &st);
                }
                UserEvent::SetDialectAuto => {
                    let mut st = state.lock().unwrap();
                    st.dialect = MarkdownDialect::Generic;
                    st.is_dialect_explicit = false;
                    if let Some(path) = st.current_file.clone() {
                        update_webview_document(&webview, &window, &mut st, &path, true);
                    }
                    #[cfg(windows)]
                    sync_win32_menu(hwnd, &st);
                }
                UserEvent::SetDialect(dialect) => {
                    let mut st = state.lock().unwrap();
                    st.dialect = dialect;
                    st.effective_dialect = dialect;
                    st.is_dialect_explicit = true;
                    if let Some(path) = st.current_file.clone() {
                        update_webview_document(&webview, &window, &mut st, &path, true);
                    }
                    #[cfg(windows)]
                    sync_win32_menu(hwnd, &st);
                }
                UserEvent::SetTheme(theme) => {
                    let mut st = state.lock().unwrap();
                    st.theme = theme.clone();
                    window.set_theme(preferred_window_theme(&theme));
                    let _ = webview.evaluate_script(&format!("window.__mdvuSetTheme?.({theme:?});"));
                    if let Some(path) = st.current_file.clone() {
                        update_webview_document(&webview, &window, &mut st, &path, true);
                    }
                    #[cfg(windows)]
                    sync_win32_menu(hwnd, &st);
                }
                UserEvent::ZoomIn => {
                    let mut st = state.lock().unwrap();
                    st.zoom_level = ZoomPolicy::next_step(st.zoom_level);
                    let label = ZoomPolicy::format_percentage(st.zoom_level);
                    let _ = webview.evaluate_script(&format!(
                        "window.__mdvuSetZoom?.({}, {label:?});",
                        st.zoom_level
                    ));
                }
                UserEvent::ZoomOut => {
                    let mut st = state.lock().unwrap();
                    st.zoom_level = ZoomPolicy::previous_step(st.zoom_level);
                    let label = ZoomPolicy::format_percentage(st.zoom_level);
                    let _ = webview.evaluate_script(&format!(
                        "window.__mdvuSetZoom?.({}, {label:?});",
                        st.zoom_level
                    ));
                }
                UserEvent::ZoomReset => {
                    let mut st = state.lock().unwrap();
                    st.zoom_level = ZoomPolicy::DEFAULT_ZOOM;
                    let _ = webview.evaluate_script("window.__mdvuSetZoom?.(1.0, '100%');");
                }
                UserEvent::SetZoom(raw_input) => {
                    let mut st = state.lock().unwrap();
                    st.zoom_level = ZoomPolicy::parse_manual_input(&raw_input, st.zoom_level);
                    let label = ZoomPolicy::format_percentage(st.zoom_level);
                    let _ = webview.evaluate_script(&format!(
                        "window.__mdvuSetZoom?.({}, {label:?});",
                        st.zoom_level
                    ));
                }
                UserEvent::Find => {
                    let _ = webview.evaluate_script("window.__mdvuFocusFind?.();");
                }
                UserEvent::FindNext => {
                    let _ = webview.evaluate_script("window.__mdvuFindNext?.();");
                }
                UserEvent::FindPrev => {
                    let _ = webview.evaluate_script("window.__mdvuFindPrev?.();");
                }
                UserEvent::EditUndo => {
                    let _ = webview.evaluate_script("document.execCommand('undo');");
                }
                UserEvent::EditRedo => {
                    let _ = webview.evaluate_script("document.execCommand('redo');");
                }
                UserEvent::EditCut => {
                    let _ = webview.evaluate_script("document.execCommand('cut');");
                }
                UserEvent::EditCopy => {
                    let _ = webview.evaluate_script("document.execCommand('copy');");
                }
                UserEvent::EditPaste => {
                    let _ = webview.evaluate_script("document.execCommand('paste');");
                }
                UserEvent::EditSelectAll => {
                    let _ = webview.evaluate_script("document.execCommand('selectAll');");
                }
                UserEvent::ToggleFullscreen => {
                    let is_fullscreen = window.fullscreen().is_some();
                    window.set_fullscreen(if is_fullscreen {
                        None
                    } else {
                        Some(tao::window::Fullscreen::Borderless(None))
                    });
                    if ui_script.is_some() {
                        let _ = webview.evaluate_script(&format!("window.__mdvuAuditFullscreen={};", !is_fullscreen));
                    }
                }
                UserEvent::ShowAbout => {
                    let _ = webview.evaluate_script("window.__mdvuShowAbout?.();");
                }
                UserEvent::OpenRepo => {
                    open_external_url("https://github.com/stpork/mdvu");
                }
                UserEvent::Exit => {
                    let _ = fs::remove_file(&shell_path);
                    *control_flow = ControlFlow::Exit;
                }
            },

            TaoEvent::WindowEvent { window_id, event: win_event, .. } if window_id == window.id() => match win_event {
                WindowEvent::CloseRequested => {
                    let _ = fs::remove_file(&shell_path);
                    *control_flow = ControlFlow::Exit;
                }
                WindowEvent::DroppedFile(path) => {
                    if path.is_dir() {
                        let _ = proxy.send_event(UserEvent::OpenFolder(path));
                    } else {
                        let _ = proxy.send_event(UserEvent::OpenFile(path));
                    }
                }
                WindowEvent::MouseInput {
                    state: ElementState::Released,
                    button,
                    ..
                } => match button {
                    MouseButton::Other(1) => {
                        let _ = proxy.send_event(UserEvent::GoBack);
                    }
                    MouseButton::Other(2) => {
                        let _ = proxy.send_event(UserEvent::GoForward);
                    }
                    _ => {}
                },
                WindowEvent::ModifiersChanged(new_mods) => {
                    modifiers = new_mods;
                }
                WindowEvent::KeyboardInput { event: key_event, .. } if key_event.state == ElementState::Pressed => {
                        let is_ctrl = modifiers.control_key();
                        let is_shift = modifiers.shift_key();
                        let is_alt = modifiers.alt_key();

                        match key_event.physical_key {
                            KeyCode::F5 => {
                                let _ = proxy.send_event(UserEvent::FileChanged);
                            }
                            KeyCode::F11 => {
                                let _ = proxy.send_event(UserEvent::ToggleFullscreen);
                            }
                            KeyCode::F3 => {
                                if is_shift {
                                    let _ = proxy.send_event(UserEvent::FindPrev);
                                } else {
                                    let _ = proxy.send_event(UserEvent::FindNext);
                                }
                            }
                            KeyCode::KeyG if is_ctrl => {
                                if is_shift {
                                    let _ = proxy.send_event(UserEvent::FindPrev);
                                } else {
                                    let _ = proxy.send_event(UserEvent::FindNext);
                                }
                            }
                            KeyCode::KeyO if is_ctrl => {
                                if is_shift {
                                    let _ = proxy.send_event(UserEvent::TriggerOpenFolder);
                                } else {
                                    let _ = proxy.send_event(UserEvent::TriggerOpenFile);
                                }
                            }
                            KeyCode::KeyR if is_ctrl => {
                                let _ = proxy.send_event(UserEvent::FileChanged);
                            }
                            KeyCode::KeyF if is_ctrl => {
                                let _ = proxy.send_event(UserEvent::Find);
                            }
                            KeyCode::KeyB if is_ctrl && !is_shift => {
                                let _ = proxy.send_event(UserEvent::ToggleTOC);
                            }
                            KeyCode::KeyD if is_ctrl && is_shift => {
                                let _ = proxy.send_event(UserEvent::ToggleNav);
                            }
                            KeyCode::KeyW if is_ctrl => {
                                if is_shift {
                                    let _ = proxy.send_event(UserEvent::ToggleFullWidth);
                                } else {
                                    let _ = proxy.send_event(UserEvent::Exit);
                                }
                            }
                            KeyCode::Equal | KeyCode::NumpadAdd if is_ctrl => {
                                let _ = proxy.send_event(UserEvent::ZoomIn);
                            }
                            KeyCode::Minus | KeyCode::NumpadSubtract if is_ctrl => {
                                let _ = proxy.send_event(UserEvent::ZoomOut);
                            }
                            KeyCode::Digit0 | KeyCode::Numpad0 if is_ctrl => {
                                let _ = proxy.send_event(UserEvent::ZoomReset);
                            }
                            KeyCode::ArrowLeft if is_alt => {
                                let _ = proxy.send_event(UserEvent::GoBack);
                            }
                            KeyCode::ArrowRight if is_alt => {
                                let _ = proxy.send_event(UserEvent::GoForward);
                            }
                            KeyCode::BracketLeft if is_ctrl => {
                                let _ = proxy.send_event(UserEvent::GoBack);
                            }
                            KeyCode::BracketRight if is_ctrl => {
                                let _ = proxy.send_event(UserEvent::GoForward);
                            }
                            KeyCode::Escape if window.fullscreen().is_some() => {
                                window.set_fullscreen(None);
                            }
                            _ => {}
                        }
                }
                _ => {}
            },
            _ => {}
        }
        #[cfg(windows)]
        if !matches!(*control_flow, ControlFlow::ExitWithCode(_)) {
            if let Some(result) = diagram_worker.poll() { let _ = webview.evaluate_script(&format!("window.__mdvuDiagramResult?.({result});void 0")); }
            if let Some(deadline) = diagram_worker.deadline() { *control_flow = ControlFlow::WaitUntil(deadline); }
        }
        #[cfg(coverage)]
        if matches!(*control_flow, ControlFlow::ExitWithCode(_)) {
            dump_coverage_before_exit();
        }
    });
}

// Windows process::exit (also used by Tao) calls ExitProcess, bypassing the
// profiling runtime's C atexit writer. This hook exists only in coverage builds.
#[cfg(coverage)]
fn dump_coverage_before_exit() {
    unsafe extern "C" {
        fn __llvm_profile_dump() -> std::ffi::c_int;
    }
    // SAFETY: instrument-coverage links LLVM's documented, argument-free API.
    // dump marks the profile as written, preventing a second dump at C exit.
    if unsafe { __llvm_profile_dump() } != 0 {
        eprintln!("Cannot write LLVM coverage profile");
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args = match Args::try_parse() {
        Ok(a) => a,
        Err(err) => {
            attach_console();
            let _ = err.print();
            #[cfg(coverage)]
            dump_coverage_before_exit();
            std::process::exit(err.exit_code());
        }
    };

    if args.is_headless() {
        attach_console();
        if let Err(e) = run_headless(args) {
            eprintln!("mdvu error: {e}");
            let _ = io::stderr().flush();
            #[cfg(coverage)]
            dump_coverage_before_exit();
            std::process::exit(1);
        }
        let _ = io::stdout().flush();
        #[cfg(coverage)]
        dump_coverage_before_exit();
        std::process::exit(0);
    }

    ensure_webview2_runtime_env();
    if let Err(e) = run_gui(args) {
        attach_console();
        eprintln!("mdvu error: {e}");
        #[cfg(coverage)]
        dump_coverage_before_exit();
        std::process::exit(1);
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use mdvu_core::{TocEntry, VaultItem};

    #[test]
    fn unreadable_diagram_displays_the_file_error() {
        let path = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("Cargo.toml")
            .join("missing.puml");
        let (_, _, doc, _) = read_document(&path, MarkdownDialect::Generic, false, "light", true);
        assert_eq!(doc.title.as_deref(), Some("Error Opening Document"));
        assert!(!doc.has_plantuml);
    }

    fn folder_state() -> AppState {
        AppState {
            render_sender: None,
            generation: 1,
            system_dark: false,
            current_file: None,
            history_open_pending: false,
            history_navigation: false,
            history_truncate_from: None,
            vault_root: Some(PathBuf::from("vault")),
            vault_items: Vec::new(),
            navigator_loading: false,
            current_title: String::new(),
            zoom_level: 1.0,
            last_toggle: Instant::now(),
            dialect: MarkdownDialect::Generic,
            effective_dialect: MarkdownDialect::Generic,
            is_dialect_explicit: false,
            enable_diagrams: true,
            theme: "light".into(),
            full_width: false,
            is_toc_visible: false,
            is_nav_visible: true,
            history: NavigationHistory::new(),
            katex_injected: false,
            mermaid_injected: false,
            plantuml_injected: false,
        }
    }

    #[test]
    fn history_updates_carry_the_selected_fragment_only() {
        let mut st = folder_state();
        let a = PathBuf::from("a.md");
        let b = PathBuf::from("b.md");
        st.history.record((a.clone(), None));
        st.history.record((b.clone(), Some("goal".into())));
        st.current_file = Some(st.history.go_back().unwrap().0.clone());
        assert_eq!(st.document_update("", "a.md", "", false).fragment, None);
        st.current_file = Some(st.history.go_forward().unwrap().0.clone());
        assert_eq!(
            st.document_update("", "b.md", "", false).fragment,
            Some("goal")
        );
        st.history_open_pending = true;
        let reload = st.document_update("", "b.md", "", true);
        assert_eq!(reload.fragment, Some("goal"));
        assert!(!reload.preserve_scroll);
        st.finish_history_update();
        let reread = st.document_update("", "b.md", "", true);
        assert_eq!(reread.fragment, None);
        assert!(reread.preserve_scroll);
        st.current_file = None;
        let empty = st.document_update("", "", "", false);
        assert_eq!(empty.history_index, None);
        assert_eq!(empty.fragment, None);
    }

    #[test]
    fn duplicate_navigation_preserves_forward_positions() {
        let mut st = folder_state();
        let a = PathBuf::from("a.md");
        st.record_document(a.clone(), None);
        st.finish_history_update();
        st.record_document(PathBuf::from("b.md"), None);
        st.finish_history_update();
        st.history.go_back();
        st.record_document(a, None);
        let reopened = st.document_update("", "a.md", "", false);
        assert!(reopened.can_fwd);
        assert_eq!(reopened.history_truncate_from, None);
        st.record_document(PathBuf::from("c.md"), None);
        st.record_document(PathBuf::from("d.md"), None);
        let branched = st.document_update("", "d.md", "", false);
        assert!(!branched.can_fwd);
        assert_eq!(branched.history_truncate_from, Some(1));
    }

    #[cfg(windows)]
    #[test]
    fn webview_selection_uses_numeric_versions() {
        let dir = tempfile::tempdir().unwrap();
        for name in ["150.0.10.0", "150.0.9.0", "Latest", "151.0.2"] {
            let path = dir.path().join(name);
            fs::create_dir(&path).unwrap();
            fs::write(path.join("msedgewebview2.exe"), []).unwrap();
        }
        assert_eq!(
            find_latest_webview2_dir(dir.path()),
            Some(dir.path().join("150.0.10.0"))
        );
    }

    #[test]
    fn folder_results_cannot_replace_later_file_or_folder_choices() {
        let mut state = folder_state();
        let root = PathBuf::from("vault");
        let items = vec![VaultItem {
            name: "first.md".into(),
            path: "vault/first.md".into(),
            is_dir: false,
            rel_path: None,
            children: None,
        }];
        assert!(state.apply_folder_scan(1, &root, items.clone()));
        let automatic =
            UserEvent::OpenFileWithFragment(PathBuf::from("vault/first.md"), None, Some(1));

        // A file in the same root is selected before the scan/auto-open finishes.
        state.generation += 1;
        state.current_file = Some(PathBuf::from("vault/chosen.md"));
        assert!(!state.apply_folder_scan(1, &root, Vec::new()));
        assert_eq!(state.vault_items, items);
        if let UserEvent::OpenFileWithFragment(_, _, generation) = automatic {
            assert!(!state.accepts_generation(generation));
        } else {
            panic!("Expected a generation-bound auto-open");
        }
        assert_eq!(
            state.current_file.as_deref(),
            Some(Path::new("vault/chosen.md"))
        );

        // A -> B -> A must not accept the first A scan just because roots match.
        state.generation += 1;
        state.vault_root = Some(PathBuf::from("other-vault"));
        assert!(!state.apply_folder_scan(1, &root, Vec::new()));
        state.generation += 1;
        state.vault_root = Some(root.clone());
        state.current_file = None;
        assert!(!state.apply_folder_scan(1, &root, Vec::new()));
        assert!(!state.apply_folder_scan(4, Path::new("other-vault"), Vec::new()));
        assert!(state.apply_folder_scan(4, &root, Vec::new()));
        assert!(state.vault_items.is_empty());
        assert!(state.accepts_generation(Some(4)));
        assert!(state.accepts_generation(None)); // Explicit user choices remain valid.
    }

    #[test]
    fn relative_links_keep_decoded_path_separate_from_fragment() {
        for (path, fragment) in [
            ("notes#draft.md", None),
            ("notes#draft.md", Some("section#1")),
            ("folder/схема #100%.md", Some("раздел")),
            ("notes%23draft.md", None),
        ] {
            let payload = serde_json::json!({"path": path, "fragment": fragment}).to_string();
            let link: RelativeLink = serde_json::from_str(&payload).unwrap();
            assert_eq!(link.path, PathBuf::from(path));
            assert_eq!(link.fragment.as_deref(), fragment);
        }
        for invalid in [r#""notes#draft.md""#, r#"{"fragment":"section"}"#] {
            assert!(serde_json::from_str::<RelativeLink>(invalid).is_err());
        }
    }

    #[test]
    fn native_window_theme_preserves_system_preference() {
        assert_eq!(preferred_window_theme("system"), None);
        assert_eq!(preferred_window_theme(" LIGHT "), Some(Theme::Light));
        assert_eq!(preferred_window_theme("dark"), Some(Theme::Dark));
    }

    #[test]
    fn test_cli_args_mac_and_windows_parity() {
        // Test -t (macOS style) and -T (legacy Windows alias) for theme
        let a1 = Args::try_parse_from([
            "mdvu",
            "-t",
            "dark",
            "-d",
            "obsidian",
            "--full-width",
            "README.md",
        ])
        .unwrap();
        assert_eq!(a1.theme, "dark");
        assert_eq!(a1.dialect, "obsidian");
        assert!(a1.full_width);
        assert!(!a1.is_headless());

        let a2 =
            Args::try_parse_from(["mdvu", "-T", "light", "--no-mermaid", "--navigator", "docs"])
                .unwrap();
        assert_eq!(a2.theme, "light");
        assert!(a2.no_mermaid);
        assert!(a2.navigator);

        // Test headless detection
        let a_stdout = Args::try_parse_from(["mdvu", "--stdout", "README.md"]).unwrap();
        assert!(a_stdout.is_headless());

        let a_toc = Args::try_parse_from(["mdvu", "--toc", "README.md"]).unwrap();
        assert!(a_toc.is_headless());

        let a_stdin = Args::try_parse_from(["mdvu", "-"]).unwrap();
        assert!(a_stdin.is_headless());

        let a_out =
            Args::try_parse_from(["mdvu", "README.md", "-o", "out.html", "--standalone"]).unwrap();
        assert!(a_out.is_headless());
        assert!(a_out.standalone);
    }

    #[test]
    fn gui_shell_preserves_reader_script_and_features() {
        let base_html = mdvu_core::make_html_selective(
            "<h1 id=\"intro\">Introduction</h1><p>Hello world</p>",
            "Test Doc",
            "dark",
            true,
            Some("file:///C:/docs/"),
            false,
            false,
            false,
        );
        let toc = vec![TocEntry {
            level: 1,
            title: "Introduction".to_string(),
            id: "intro".to_string(),
        }];
        let vault_items = vec![VaultItem {
            name: "README.md".to_string(),
            path: "C:/docs/README.md".to_string(),
            is_dir: false,
            rel_path: Some("README.md".to_string()),
            children: None,
        }];

        let shell = gui_shell::build_gui_html(
            &base_html,
            &toc,
            "docs",
            &vault_items,
            Some("C:/docs/README.md"),
            true,
            true,
            true,
            1.2,
            true,
            false,
        );

        assert!(shell.contains("id=\"mdvu-toolbar\""));
        assert!(shell.contains("id=\"mdvu-toc-sidebar\""));
        assert!(shell.contains("id=\"mdvu-navigator-sidebar\""));
        assert!(shell.contains("id=\"mdvu-about-backdrop\""));
        assert!(shell.contains("value=\"120%\""));
        assert!(shell.contains("https://github.com/stpork/mdvu"));
        assert!(shell.contains("mailto:finndebear@gmail.com"));
        assert!(shell.contains("shell_ready"));
        assert!(shell.contains("preserveReadingAnchor"));
        let reader = base_html
            .split_once("<script ")
            .unwrap()
            .1
            .split_once("</script>")
            .unwrap()
            .0;
        assert!(reader.contains("</head>"));
        assert!(
            shell.contains(reader),
            "Shell injection must preserve the reader script verbatim"
        );
        assert!(shell
            .contains("<article><h1 id=\"intro\">Introduction</h1><p>Hello world</p></article>"));
    }
    #[test]
    fn shell_json_cannot_close_script_and_is_nonce_authorized() {
        let (_, doc) = mdvu_core::render_markdown(
            "# `</script><script>window.auditExecuted=true</script>`",
            None,
            MarkdownDialect::Generic,
            "light",
            false,
            None,
            false,
        );
        let html = mdvu_core::make_html_selective(
            &doc.body, "test", "light", false, None, false, false, false,
        );
        let shell = gui_shell::build_gui_html(
            &html,
            &doc.toc,
            "vault",
            &[],
            None,
            true,
            false,
            false,
            1.0,
            false,
            false,
        );
        assert!(shell.contains("\\u003c/script\\u003e"));
        assert!(!shell.contains("<script>window.auditExecuted"));
        assert!(!shell.contains("<script>"));
        #[cfg(windows)]
        {
            let bridge = shell.find("window.__mdvuNativeDiagramTransport=").unwrap();
            let reader = shell.find("const nativeDiagrams=").unwrap();
            assert!(bridge < reader, "The native bridge must precede the reader");
            assert!(shell[..bridge].ends_with(
                "window.ipc={postMessage:message=>window.chrome.webview.postMessage(message)};"
            ));
        }
        if let Some(path) = std::env::var_os("MDVU_TEST_SHELL_OUTPUT") {
            std::fs::write(path, shell).unwrap();
        }
    }
}
