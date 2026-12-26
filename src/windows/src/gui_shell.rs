use mdvu_core::{escape_html, TocEntry, VaultItem, ZoomPolicy, VERSION};

#[allow(clippy::too_many_arguments)] // Host state is passed without retaining duplicate document data.
pub fn build_gui_html(
    document_html: &str,
    toc: &[TocEntry],
    vault_name: &str,
    vault_items: &[VaultItem],
    current_file_path: Option<&str>,
    is_toc_visible: bool,
    is_nav_visible: bool,
    is_full_width: bool,
    zoom_level: f64,
    can_go_back: bool,
    can_go_forward: bool,
) -> String {
    let nonce = document_html
        .split("name=\"mdvu-script-nonce\" content=\"")
        .nth(1)
        .and_then(|s| s.split('"').next())
        .unwrap_or("");
    let script_json = |json: String| {
        json.replace('<', "\\u003c")
            .replace('>', "\\u003e")
            .replace('&', "\\u0026")
    };
    let toc_json = script_json(serde_json::to_string(toc).unwrap_or_else(|_| "[]".to_string()));
    let vault_json =
        script_json(serde_json::to_string(vault_items).unwrap_or_else(|_| "[]".to_string()));
    let current_path_json = script_json(
        serde_json::to_string(&current_file_path.unwrap_or(""))
            .unwrap_or_else(|_| "\"\"".to_string()),
    );
    let zoom_label = ZoomPolicy::format_percentage(zoom_level);
    let safe_vault_name = escape_html(vault_name);
    let safe_version = escape_html(VERSION);

    let toc_tree_js = include_str!("../../../assets/toc-tree.js");
    let toc_policy = include_str!("../../../assets/sidebar-policy.json").trim();
    let toc_sizing: serde_json::Value =
        serde_json::from_str(toc_policy).expect("Embedded sidebar policy");
    let shell_css = include_str!("shell.css");
    let shell_js = include_str!("shell.js");

    let shell_html = format!(
        r##"
<div id="mdvu-app">
  <!-- Top Unified Toolbar -->
  <header id="mdvu-toolbar">\n    <button hidden id="watch-status" title="Reload and retry file monitoring">Auto-reload off · Retry</button>
    <div class="toolbar-group">
      <button id="btn-back" class="toolbar-btn" title="Go back (Alt+Left / Ctrl+[)" {back_disabled}>
        <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><polyline points="15 18 9 12 15 6"></polyline></svg>
      </button>
      <button id="btn-forward" class="toolbar-btn" title="Go forward (Alt+Right / Ctrl+])" {fwd_disabled}>
        <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><polyline points="9 18 15 12 9 6"></polyline></svg>
      </button>
      <button id="btn-toc" class="toolbar-btn {toc_active}" title="Toggle Table of Contents (Ctrl+B)">
        <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="18" height="18" rx="2" ry="2"></rect><line x1="9" y1="3" x2="9" y2="21"></line><line x1="13" y1="8" x2="18" y2="8"></line><line x1="13" y1="12" x2="18" y2="12"></line><line x1="13" y1="16" x2="18" y2="16"></line></svg>
      </button>
    </div>

    <div class="toolbar-flex"></div>

    <div class="toolbar-group">
      <div class="search-box">
        <span class="search-icon">
          <svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"></circle><line x1="21" y1="21" x2="16.65" y2="16.65"></line></svg>
        </span>
        <input id="mdvu-find-input" type="search" placeholder="Find" title="Find (Ctrl+F)" autocomplete="off" spellcheck="false" />
        <span id="mdvu-find-count" class="find-count"></span>
        <button id="btn-find-prev" class="find-nav-btn" title="Previous match (Shift+Enter / Ctrl+Shift+G / Shift+F3)">▲</button>
        <button id="btn-find-next" class="find-nav-btn" title="Next match (Enter / Ctrl+G / F3)">▼</button>
        <button id="btn-find-close" class="find-nav-btn" title="Clear search (Esc)">×</button>
      </div>
    </div>

    <div class="toolbar-group">
      <div class="zoom-group">
        <button id="btn-zoom-out" class="zoom-btn" title="Zoom Out (Ctrl+-)">−</button>
        <input id="mdvu-zoom-val" class="zoom-val" value="{zoom_label}" title="Zoom level (10%–500%). Click to edit, double-click to reset (Ctrl+0)" />
        <button id="btn-zoom-in" class="zoom-btn" title="Zoom In (Ctrl++)">+</button>
      </div>
    </div>

    <div class="toolbar-group">
      <button id="btn-full-width" class="toolbar-btn {fw_active}" title="Toggle Full Width (Ctrl+Shift+W)">
        <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="15 3 21 3 21 9"></polyline><polyline points="9 21 3 21 3 15"></polyline><line x1="21" y1="3" x2="14" y2="10"></line><line x1="3" y1="21" x2="10" y2="14"></line></svg>
      </button>
      <button id="btn-navigator" class="toolbar-btn {nav_active}" title="Toggle File Navigator (Ctrl+Shift+D)">
        <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="18" height="18" rx="2" ry="2"></rect><line x1="15" y1="3" x2="15" y2="21"></line></svg>
      </button>
    </div>
  </header>

  <!-- Split View Body Container -->
  <div id="mdvu-split-container">
    <!-- Left Sidebar: Table of Contents -->
    <aside id="mdvu-toc-sidebar" class="mdvu-sidebar mdvu-sidebar-left {toc_hidden}">
      <div class="sidebar-header">
        <span class="sidebar-title">
          <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><line x1="8" y1="6" x2="21" y2="6"></line><line x1="8" y1="12" x2="21" y2="12"></line><line x1="8" y1="18" x2="21" y2="18"></line><line x1="3" y1="6" x2="3.01" y2="6"></line><line x1="3" y1="12" x2="3.01" y2="12"></line><line x1="3" y1="18" x2="3.01" y2="18"></line></svg>
          <span>Table of Contents</span>
        </span>
        <button id="btn-toc-close" class="sidebar-close" title="Hide Table of Contents (Ctrl+B)">×</button>
      </div>
      <nav id="mdvu-toc-tree" class="sidebar-content"></nav>
      <div id="mdvu-toc-resizer" class="sidebar-resizer sidebar-resizer-left"></div>
    </aside>

    <!-- Center Main Content -->
    <main id="mdvu-main-content">
      <div id="mdvu-article-wrap" style="zoom: {zoom_level}">
        __MDVU_ARTICLE_CONTENT__
      </div>
    </main>

    <!-- Right Sidebar: File Navigator -->
    <aside id="mdvu-navigator-sidebar" class="mdvu-sidebar mdvu-sidebar-right {nav_hidden}">
      <div id="mdvu-nav-resizer" class="sidebar-resizer sidebar-resizer-right"></div>
      <div class="sidebar-header">
        <span class="sidebar-title" title="{safe_vault_name}">
          <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z"></path></svg>
          <span id="nav-vault-name">{safe_vault_name}</span>
        </span>
        <button id="btn-nav-close" class="sidebar-close" title="Hide File Navigator (Ctrl+Shift+D)">×</button>
      </div>
      <div class="nav-mode-bar">
        <div class="nav-mode-group" title="Switch between folder tree and flat file list">
          <button id="btn-nav-mode-tree" class="nav-mode-btn active" type="button">Tree</button>
          <button id="btn-nav-mode-list" class="nav-mode-btn" type="button">List</button>
        </div>
      </div>
      <div id="mdvu-nav-tree" class="sidebar-content"></div>
    </aside>
  </div>

  <!-- Interactive About Modal (matching macOS AboutPanel.swift) -->
  <div id="mdvu-about-backdrop" role="dialog" aria-modal="true" aria-label="About mdvu">
    <div class="about-card">
      <button id="btn-about-close" class="about-close" title="Close (Esc)">×</button>
      <svg width="112" height="112" viewBox="0 0 256 256" fill="none" xmlns="http://www.w3.org/2000/svg">
        <rect x="16" y="16" width="224" height="224" rx="48" fill="#F6F8FB" stroke="#DCE3EE" stroke-width="4"/>
        <path d="M176 16L240 80H196C184.954 80 176 71.0457 176 60V16Z" fill="#007AFF"/>
        <text x="38" y="122" font-family="system-ui,-apple-system,Segoe UI,sans-serif" font-size="82" font-weight="800" fill="#102542">MD</text>
        <rect x="40" y="142" width="128" height="10" rx="5" fill="#B8C5D6"/>
        <rect x="40" y="162" width="112" height="10" rx="5" fill="#B8C5D6"/>
        <rect x="40" y="182" width="96" height="10" rx="5" fill="#B8C5D6"/>
        <rect x="40" y="202" width="68" height="10" rx="5" fill="#0088FF"/>
        <circle cx="196" cy="196" r="34" fill="#1B3B6F"/>
        <path d="M170 196C176 183 185 178 196 178C207 178 216 183 222 196C216 209 207 214 196 214C185 214 176 209 170 196Z" fill="#FFFFFF"/>
        <circle cx="196" cy="196" r="10" fill="#0088FF"/>
        <circle cx="196" cy="196" r="5" fill="#102542"/>
        <circle cx="199" cy="193" r="2" fill="#FFFFFF"/>
      </svg>
      <a class="about-title" href="https://github.com/stpork/mdvu" data-external="https://github.com/stpork/mdvu" title="https://github.com/stpork/mdvu">mdvu</a>
      <div class="about-subtitle">Markdown and Mermaid Viewer</div>
      <div class="about-version">
        Version: <a href="https://github.com/stpork/mdvu/releases/tag/v{safe_version}" data-external="https://github.com/stpork/mdvu/releases/tag/v{safe_version}" title="https://github.com/stpork/mdvu/releases/tag/v{safe_version}">{safe_version}</a>
      </div>
      <div class="about-copy">
        Copyright © 2026 <a href="mailto:finndebear@gmail.com" data-external="mailto:finndebear@gmail.com" title="mailto:finndebear@gmail.com">Finn de Bear</a>
      </div>
    </div>
  </div>
</div>

<script nonce="{nonce}">
{toc_tree_js}
window.__mdvuInitialTOC = {toc_json};
window.__mdvuInitialVault = {vault_json};
window.__mdvuCurrentPath = {current_path_json};
window.__mdvuTOCPolicy = {toc_policy};
{shell_js}
</script>
"##,
        back_disabled = if can_go_back { "" } else { "disabled" },
        fwd_disabled = if can_go_forward { "" } else { "disabled" },
        toc_active = if is_toc_visible { "active" } else { "" },
        toc_hidden = if is_toc_visible { "" } else { "hidden" },
        nav_active = if is_nav_visible { "active" } else { "" },
        nav_hidden = if is_nav_visible { "" } else { "hidden" },
        fw_active = if is_full_width { "active" } else { "" },
    );

    // Install the bridge before the reader script. WebView2 initialization scripts
    // may be registered after the first file navigation has already started.
    #[cfg(windows)]
    let native_bridge = format!(
        r#"<script nonce="{nonce}">window.ipc={{postMessage:message=>window.chrome.webview.postMessage(message)}};window.__mdvuNativeDiagramTransport={{post:job=>window.ipc.postMessage('diagram_render:'+JSON.stringify(job)),cancel:()=>window.ipc.postMessage('diagram_cancel')}};</script>"#
    );
    #[cfg(not(windows))]
    let native_bridge = "";
    let shell_css = shell_css
        .replace("__TOC_DEFAULT__", &toc_sizing["defaultWidth"].to_string())
        .replace("__TOC_MIN__", &toc_sizing["minimumWidth"].to_string())
        .replace("__TOC_ROW__", &toc_sizing["rowHeight"].to_string())
        .replace("__TOC_FONT__", &toc_sizing["fontSize"].to_string())
        .replace("__NAV_DEFAULT__", &toc_sizing["navigatorWidth"].to_string())
        .replace(
            "__TOC_MAX__",
            &(toc_sizing["maximumFraction"].as_f64().unwrap() * 100.0).to_string(),
        );
    // Match the trusted reader's opening tag: its JavaScript contains HTML
    // strings, including </head>, which are not document insertion points.
    let reader_tag = format!("<script nonce=\"{nonce}\">");
    let pos = document_html.find(&reader_tag).unwrap_or(0);
    let (head, rest) = document_html.split_at(pos);
    let with_css = format!("{head}{native_bridge}<style>{shell_css}</style>{rest}");

    if let (Some(art_start), Some(art_end)) =
        (with_css.find("<article>"), with_css.rfind("</article>"))
    {
        let before_article = &with_css[..art_start];
        let article_content = &with_css[art_start..art_end + "</article>".len()];
        let after_article = &with_css[art_end + "</article>".len()..];

        let injected_shell = shell_html.replace("__MDVU_ARTICLE_CONTENT__", article_content);
        format!("{before_article}{injected_shell}{after_article}")
    } else {
        with_css
    }
}
