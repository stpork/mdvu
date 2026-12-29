# Changelog

All notable changes to **mdvu** are documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.7.2] - 2026-12-29

### Fixed

- Keep search matches highlighted as code scrolls into view. Large code blocks with unfinished strings or comments no longer stall syntax highlighting.
- Keep light and dark diagram caches separate when switching themes. Preserve word boundaries in multiline headings and keyboard focus when collapsing the table of contents.
- On macOS, remember the file navigator, keep watching documents across file replacements, and respect changes to reading width and automatic dialect detection while loading documents.
- On macOS, keep snapshots from changing saved layout preferences and report unsupported snapshot inputs immediately.
- On Windows, apply the latest search query before navigating matches, commit zoom edits once and avoid a second render at startup in dark mode.
- On Windows, keep folder listings current when switching documents, open files with Enter and toggle folders once on double-click.

## [0.7.1] - 2026-12-29

### Changed

- Reduce the installed size of MDVu on macOS and Windows and speed up Markdown parsing, especially in documents with large code blocks.
- Reuse cached diagrams across compatible updates. On macOS, prepare the diagram engine as soon as the first text appears when a diagram is near the top of the document.
- Open the project website, release notes and support email directly from the About window.
- Refresh the one-screen example and update eight transitive Rust dependencies.

### Fixed

- Resolve bundled assets when the macOS command-line tool starts through a symbolic link.
- In the sandboxed Mac build, load local images and request folder access when following links to other documents.

## [0.7.0] - 2026-12-27

### Added

- Open Mermaid JSON, YAML and `c4-beta` diagrams and embed a sequence diagram in a flowchart. The shared diagram catalogue now covers 84 examples.

### Fixed

- Keep the current reading position when retrying a document, isolate pending updates across file switches and preserve links, headings and editorial markup around math and folded content.
- Check snapshot destinations before opening a macOS window and avoid unnecessary layout work during search.

- Keep PlantUML regex captions and packet offsets inside the SVG, allow room for Salt and Gantt labels, and improve dark-mode contrast for named regex groups in the reader and HTML exports.

### Changed

- Sign macOS releases with Developer ID and notarize the app and disk image with Apple. The new bundle identifier is `com.st.mdvu`. Existing preferences migrate on first launch.

- Upgrade the offline renderer to Mermaid 13.0.0 with built-in ZenUML and explicit ELK layout registration. The compressed Mermaid bundle is 25% smaller.
- Update KaTeX to 0.19.2, the Windows file watcher to notify 9.0.1 and the locked Rust dependencies.

## [0.6.1] - 2026-12-14

### Fixed

- Keep each window on its selected document during rapid switches. Back and Forward restore reading positions and anchors, and opening an empty folder clears the previous document.
- Recover from failed WebKit navigation on macOS and preserve file changes received while a document is loading. Snapshots wait briefly for layout and visible diagrams, report loading failures, and return an error while the screen is locked.
- Restore the correct history entry on Windows and reload the current document even when other files in the folder keep changing.
- Preserve Markdown content around YAML front matter, code fences, literal TeX, folded callouts, and inline formatting. Fix heading anchors, search across formatted text, and Obsidian links. Audio, video, and PDF attachments open as links.
- Prevent HTML export from overwriting its input, including through file aliases. Windows follows output symlinks, preserves existing access controls, and refuses updates when another writer holds a conflicting lock.

### Changed

- Collect CLI `--toc` headings without rendering HTML. Standalone HTML reuses cached diagram SVGs and embeds engines only when the document needs them.
- Statically link the Windows MSVC runtime and WebView2 loader into the MSI and portable build. The viewer still uses the installed WebView2 Runtime.
- Update ZenUML Core to 4.17.1, Viz.js to 3.32.0 with Graphviz 16.1.3, and Marked to 18.4.1. Update Serde, serde_json, getrandom, and memchr.

### Validation

- Extend regression coverage for rapid navigation, snapshots, Markdown dialects, export, and native diagram rendering on both platforms.
- Check the Windows MSI on a clean runner, including installation, launch, and removal in both system and user scopes.

## [0.6.0] - 2026-12-05

### Added

- Open, drop and export standalone Mermaid (`.mmd`, `.mermaid`), ZenUML (`.zenuml`), PlantUML (`.puml`, `.plantuml`, `.pu`, `.iuml`, `.wsd`) and Graphviz (`.dot`, `.gv`) sources. The navigator, Finder and Windows **Open with** recognize these files.
- Render `dot` and `graphviz` Markdown fences and PlantUML `@startdot` blocks with the embedded Graphviz 16.1.0 engine. Include built-in PlantUML themes. Verify Chen ER, Creole and the other examples in the [80-example diagram gallery](https://stpork.github.io/mdvu/diagrams/).

### Changed

- Update the offline stack to Mermaid 12.4.1, ZenUML Core 4.15.2, ELK 0.12.2, PlantUML Core 1.2026.10 and Viz.js 3.31.0. Pin Marked 18.4.0 and DOMPurify 3.5.1. Keep KaTeX 0.19.1 for Markdown math.
- Compress the offline engines with Brotli. macOS uses the system decoder and shares one compressed copy across both architectures in universal packages. Windows embeds the compressed assets and uses the Rust decoder. Runtime changes invalidate cached SVGs.
- Update reader Find to Unicode 18.0.0 simple case folding. Update Windows native dependencies, including Tao 0.38.0, Wry 0.58.2, notify 9.0.0 and rfd 0.18.0. Package the dual-scope MSI with WiX 7.0.1.

### Fixed

- Preserve multiline HTML-like labels in DOT and render PlantUML DOT blocks with comments around the directive. Report unavailable standalone PlantUML math and LaTeX typesetting as an error.
- Keep Windows file-read errors visible when a standalone diagram cannot be opened.
- Preserve Markdown priority when opening folders that also contain diagram sources. Build the Windows MSI when Cargo writes its artifacts outside the checkout.
- Keep automatic folder opening within the selected directory. Verify and extract WiX from its pinned installer for each Windows package build.

### If macOS blocks MDVu

Verify the downloaded DMG or ZIP against its published SHA-256, then move `mdvu.app` to Applications. If macOS cannot verify the developer, try opening MDVu and choose **System Settings → Privacy & Security → Open Anyway**. [Apple’s first-launch instructions](https://support.apple.com/en-us/102445)

You can also remove the quarantine attribute from this verified copy in Terminal, then open MDVu again. For a home-folder installation, replace the path with `"$HOME/Applications/mdvu.app"`.

```sh
xattr -dr com.apple.quarantine /Applications/mdvu.app
```

If macOS reports malware or a damaged app after verification, discard that copy and download the installer again.

## [0.5.3] - 2026-10-30

### Changed
- Upgrade offline rendering engines to their latest stable releases: ZenUML Core 4.12.1, ELK 0.12.1, KaTeX 0.19.1, and Marked 18.1.2; regenerate locked, compressed LZMA Ultra renderer bundles.
- Update pulldown-cmark to 0.13.6 in mdvu-core, incorporating upstream security fixes for potential denial-of-service and quadratic parsing of nested wikilinks while retaining SIMD acceleration.
- Update lzma-rust2 to 0.24.0 for improved bounded decompression and minimal memory footprint.

### Validation
- Pass all 101 Swift/AppKit/WebKit tests and 51 Rust workspace tests on macOS.
- Pass 20 repository and runtime asset integrity checks.
- Verify offline diagram rendering, compound ELK layouts, nested ZenUML sequences, and KaTeX math formulas.

## [0.5.2] - 2026-10-19

### Changed
- Update all direct Rust dependencies to their latest stable releases, including pulldown-cmark 0.13.4, linkify 0.11.0, getrandom 0.4.3, Tao 0.37.1, Wry 0.57.0, notify 8.2.0, rfd 0.17.2 and current Windows/WebView2 bindings. Migrate OS randomness and WebView construction to the new APIs.
- Upgrade the offline ZenUML core to 4.7.2 and ELK to 0.12.0. Override the Mermaid/plugin dependency constraints, share KaTeX 0.19.0 and use Marked 18.1.1; regenerate the locked, compressed renderer bundle and invalidate older diagram caches.
- Enable pulldown-cmark's runtime-detected x86-64 SIMD paths and the optimized ARM64/x86-64 LZMA decoder. Retain portable CPU baselines and the existing automatic NEON/AVX2 byte scanning.

### Validation
- Pass 101 Swift/AppKit/WebKit tests, 45 shared Rust tests and 20 repository checks on macOS ARM64; build both ARM64 and Intel macOS slices.
- Pass 54 Rust workspace tests and 126 system checks on native Windows x64, including all 40 Markdown fixtures, caption controls and light/dark/system themes.
- Verify the 73-example diagram catalogue, compound ELK graphs, nested ZenUML calls, math, and forward/backward diagram visibility in large documents on both platforms.
- Add regression checks for UTF-8 and HTML escaping at SIMD vector boundaries and for engine overrides reaching every locked dependency copy.

## [0.5.1] - 2026-10-19

### Fixed
- Delay macOS filename quick-open until the system double-click interval expires; a second click cancels the dialog and toggles native window Zoom. Preserve titlebar dragging, toolbar controls and the document path menu.
- Restore the normal window frame as AppKit's zoom user state after first presentation, so an expanded window can shrink again after relaunch. Route unhandled unified-toolbar double-clicks to the native Zoom/Minimize action once.
- Restore standard macOS Services, Hide, Window → Minimize / Zoom, and View → Full Screen commands; preserve saved and existing window positions and enforce a usable minimum window size.
- Extend Windows native frame regression checks to cover caption hit testing, double-click maximize/restore with original bounds, system menu commands and minimize/restore.
- Respect the macOS automatic window tabbing preference instead of forcing new documents into tabs.

### Changed
- Shorten README by removing the performance benchmark, architecture and release-publishing sections; consolidate architecture, verification and publishing instructions in ARCHITECTURE.md.

### Validation
- 100 Swift/AppKit/WebKit tests and 18 repository checks pass locally.
- Repeated filename and blank-titlebar double-clicks expand and restore the window; single-click opens the file dialog after the system double-click interval.
- Native Windows caption, maximize/restore, system menu and minimize/restore checks pass in system, light and dark themes.

## [0.5.0] - 2026-10-19

### Repository maintenance
- Refresh installation, CLI, architecture and verification documentation against the merged macOS/Windows codebase.
- Enforce Rust formatting and lint checks, remove unused helpers and stale version fallbacks, and make macOS cleanup remove Rust build output too.
- Replace the installer-branding tool's custom PNG decoder, resampler and BMP writer with Pillow, already used by the optional visual reference tools.
- Align native benchmark defaults and option handling; report failed or missing benchmark input with a nonzero exit code. Share the macOS About/CLI version lookup.

### Release distribution
- Publish the universal macOS DMG, ARM/Universal/Intel portable ZIPs, Windows x64 MSI and portable ZIP together, with SHA-256 sidecars and a source-commit manifest.
- Keep releases as drafts until the complete upload is verified; reuse tested CI builds and never replace public release assets.
- Document installer availability and measured UI/size results separately from marketing claims.


### Added
- **Cross-Platform Rust Core (`src/core`)**:
  - High-throughput pull parser powered by `pulldown-cmark` with GFM extensions.
  - Dialect preprocessing pipeline supporting Obsidian callouts, wikilinks, embeds, MkDocs admonitions, Docusaurus/VuePress containers, CriticMarkup, sub/superscript, GitLab TOC, and YAML frontmatter.
  - Embedded offline diagram and math engines compressed with LZMA Ultra (Mermaid 12.2.0 + ZenUML 1.0.1, PlantUML Core 1.2026.9 + Viz.js 3.31.0 / Graphviz 16.1.0, and KaTeX 0.19.0).
  - Stable C-ABI foreign function interface (`src/core/include/mdvu_core.h`) for Swift and external language bindings.
- **Windows Native Desktop Application (`src/windows`)**:
  - Standalone desktop Markdown viewer (`mdvu.exe`) using native Win32 window management and the Microsoft Edge WebView2 runtime.
  - DWM Windows 11 immersive dark mode window titlebars.
  - Native Win32 menu bar and standard title bar; reader toolbar and sidebars inside WebView2.
  - Live file watcher (`notify`) with directory-level monitoring, debounced reloading, and atomic save tracking for editors like VS Code, Notepad++, and Vim.
  - Full keyboard shortcuts (`Ctrl+O`, `Ctrl+R` / `F5`, `Ctrl++` / `Ctrl+-` / `Ctrl+0`, `Ctrl+B`, `F11`).
- **Unified Single-Binary Architecture**:
  - Unified interactive GUI viewer and headless CLI compiler into a single executable `mdvu` (`mdvu.exe` on Windows).
  - Automatically switches between GUI and headless modes based on passed command-line flags (`-o`, `--stdout`, `--toc`, `-s`, stdin `-`).
  - Added Win32 `AttachConsole` dynamic hook to wire standard I/O to terminal callers without console window flashing on double-click.
- **Swift FFI Bridge (`MdvuCoreBridge.swift`)**:
  - Integration bridge connecting the macOS AppKit application to `mdvu-core` with memory-safe scoped closures (`withOptionalCString`).
- **Cross-Platform Build & CI/CD Tooling**:
  - Added root `build.ps1` and `build.cmd` scripts for native Windows compilation and release packaging.
  - Added `windows` command to `build.sh` and created standalone POSIX `scripts/build-windows.sh`.
  - Added automated GitHub Actions Windows CI/CD pipeline (`.github/workflows/ci.yml`) producing release zip archives with SHA-256 sidecars.

### Security & Performance
- **GFM Security Tagfilter**:
  - Disarms malicious `<script>`, `<iframe>`, `<textarea>`, `<title>`, `<xmp>`, `<noembed>`, `<noframes>`, and `<plaintext>` tags across block and inline HTML, while preserving user-defined `<style>` blocks per MDVu specification.
- **Deterministic Diagram Caching**:
  - Replaced length-based cache keys with four domain-separated 64-bit digests (`compute_diagram_cache_key`) covering source, theme, app version and runtime manifest.
- **Memory Safety & NUL-Termination**:
  - Ensured all FFI string pointers returned by `mdvu-core` are NUL-terminated via `CString` backing in `assets.rs`.
  - Removed dangling `mdvu_string_free` export.
- **TOC Anchor Deduplication**:
  - Implemented duplicate slug counting in Rust core matching `app.js` browser anchor behavior.

### Fixed and improved
- Recognize fenced diagram/math languages independently of trailing titles and attributes, preserving renderer selection and cache identity.
- Keep macOS `--dialect auto`/`automatic` in automatic mode, including after an explicit dialect selection.
- Reject obsolete Windows folder scans and queued automatic file selections by navigation generation, including repeated visits to the same root.
- Clear Windows find debounce state after execution or cancellation so Enter/Shift+Enter navigate immediately after a completed search.
- Ignore completed navigator scans whose results arrive after a different root is selected; cancellation alone does not identify the current scan.
- Fix Windows MSI scope/directory resolution and Start Menu/association paths; wire Finish to close the successful installation dialog. Add native UI installation, launch and uninstall regression tests for admin and non-admin tokens.
- Keep competitor applications, ad hoc comparison tools and raw research results out of Git while preserving local evidence; derive native catalogue checks from the fixture itself.
- Make build checks include shared Rust tests, reject missing release architectures/loaders, package the selected release output only and keep version validation read-only during packaging.
- Preserve the macOS reader and loaded math runtime through error pages so subsequent documents render formulas correctly.
- Keep decoded Windows link paths separate from fragments, including filenames containing `#` and `%`.
- Update all release/native/Rust versions together and verify packaged CLI versions against release metadata.
- Bundle C4-PlantUML 2.14.0 and ArchiMate 3.2.2; reuse Graphviz for DOT and the Mermaid engine for standalone ZenUML fences.
- Keep one compressed-runtime resource copy in Universal macOS bundles; run native diagrams in isolated renderers on both platforms.
- Preserve unrelated warm SVG entries when replacing an entry at the cache limit.
- Maintain the verified 73-example catalogue and distinguish current cold/warm comparison data from historical prepared-profile measurements.

## [0.4.1] - 2026-09-15

### Fixed
- Snapshot mode uses the primary display so changing the active monitor does not change screenshot rasterization.
- TOC and in-document anchor navigation on local files: a `history.pushState` / `replaceState` SecurityError no longer prevents scrolling. Native navigation history continues to track the jump.
- Clicking an already selected TOC item returns to its heading after manually scrolling away; keyboard selection remains supported.
- WebKit regression tests return explicit JavaScript values, avoiding the nil-result async bridge crash observed on the macOS 14 GitHub runner.
- The one-screen fixture test resolves its path relative to the checkout instead of silently skipping outside a developer's machine.
- CLI and About fallback versions match 0.4.1; the About source-tree plist lookup uses the repository root.

### Changed
- Both pane headers share an icon/title/close layout; the TOC × button hides its pane through the existing toolbar/menu toggle.
- Left pane now contains only the table of contents; the right file navigator offers Tree / List modes with a shared view and synchronized document selection.
- Opening a folder shows its recursive list on the right and keeps that folder as the navigation root. Removed the duplicate left file table, directory scan and relative-path storage.
- List scanning runs on a shared bounded background queue. Mode changes release inactive models; obsolete scans cancel, and window teardown releases the navigator. Tree and list skip packages and directory symlinks.
- TOC regression coverage verifies actual scroll position for both push and replace navigation and handles missing targets.
- CI preserves test output as an artifact even on failure and limits the job duration.
- README and architecture documentation distinguish measured parser throughput, WebKit's separate processes, advisory cache limits, and hardware-dependent UI performance.
- Drained temporary Foundation buffers after parsing/decompression, captured only dialect metadata in queued UI completion, and consolidated compressed resource loading without removing its LZFSE fallback.
- Retained optimized release flags, WebView prewarming, shared SVG cache, lazy LZMA resources, and all parser/diagram features.

### Validation
- 64 tests passed, including navigator selection, scan cancellation, inactive model release and navigator lifetime. Real TOC clicks, including re-clicking after manual scrolling, verified in the installed 0.4.1 build.
- Universal visual regression passed for `test-complete.md` and `test-onescreen.md` (normalized RMS 0.00000 / 0.00148); references updated only for the requested TOC icon/title/close header; comparison tolerances unchanged.
- arm64, x86_64 and Universal ZIPs plus Universal DMG built; ad-hoc signature and all SHA-256 sidecars verified.
- Native arm64 parser benchmark: five iterations after warmup using repetitions of `test-light.md`; medians for 1/5/10/25 MiB were 61.57/309.04/617.67/1556.82 ms. These measure parsing, not DOM rendering, scrolling or diagram execution.
- Native executable: 720,240 bytes; native/Universal app disk allocation: 3,488/4,272 KiB. ZIP sizes: arm64 3,114,687 bytes, x86_64 3,145,820 bytes, Universal 3,431,673 bytes; DMG 3,800,779 bytes. Signing and packaging metadata can change subsequent archive sizes.
- Measurements do not establish fixed FPS, zero leaks or the minimum possible size. WebKit uses auxiliary processes and cache limits are advisory.

## [0.4.0] - 2026-09-15

### Added
- **Obsidian-Style File & Vault Navigator Pane (`⌥⌘D`)**:
  - Integrated collapsible right-hand file navigation pane with hierarchical tree view (`VaultNavigatorView`, `VaultOutlineView`).
  - Automatic vault root detection (`VaultScanner.findVaultRoot`): intelligently scans up the folder hierarchy for `.obsidian` or `.git` boundaries (up to 20 levels), anchoring the vault tree at the true repository or knowledge base root.
  - On-demand lazy scanning (`loadChildrenIfNeeded`): child directories are scanned only when expanded, keeping memory and CPU footprint near zero even in vaults with thousands of Markdown notes.
  - Auto-reveal and selection: opening or switching documents automatically expands parent folders and highlights the active file.
  - Native keyboard navigation: Return/Enter key opens files or expands/collapses folders; double-click toggles directories; single-click opens notes.
  - CLI flag `--navigator`: launch directly with the navigator pane open (`mdvu --navigator <path>`).
- **Push-On / Push-Off Toolbar Button States**:
  - Table of Contents (`Contents`) and File Navigator (`Navigator`) toolbar buttons use textured `.pushOnPushOff` styles that stay visually depressed when their corresponding panes are active.
  - Synchronized across keyboard shortcuts (`^⌘S`, `⌥⌘D`), menu items (`View → Show/Hide Table of Contents`, `View → Show/Hide File Navigator`), and toolbar clicks.
- **Dynamic Back / Forward Toolbar Button Validation**:
  - Segmented history navigation control in the toolbar dynamically enables or disables individual segments based on `navigationHistory.canGoBack` and `navigationHistory.canGoForward`, providing clear visual state and eliminating dead clicks.

### Changed
- **Adaptive 3-Pane Split View Coordinator**:
  - Unified `rebuildSplitSubviews()` managing 1, 2, or 3 panes (`[sidebarContainer, webView, vaultNavigatorView]`) inside an autoresizing `NSSplitView`.
  - Configured split view holding priorities (`.defaultLow` for document web view, `.defaultHigh` for sidebars) so window resizing gracefully stretches the document reading area.
  - Available width clamping: prevents navigator or sidebar from squeezing the Markdown document web view below 200px.
- **CLI Flag Filtering in Application Delegate**:
  - `AppDelegate.application(_:openFiles:)` filters out CLI flags (e.g. `--navigator`, `--snapshot`) so external launch events or drag-and-drop operations do not treat command options as document paths.
  - Suppressed modal `NSAlert` dialogs during `--snapshot` runs, piping error messages to `stderr` to prevent headless execution hangs.
- **Vault Tree Enumeration Performance**:
  - Optimized `VaultScanner.scanChildren` to consume cached kernel metadata (`[.isDirectoryKey]`) from `contentsOfDirectory`, eliminating redundant `stat` system calls for every child entry.
  - Standardized canonical URLs upon initialization in `VaultItem`, eliminating repetitive path canonicalization during tree lookups and equality checks.
- **Asynchronous Runtime Decompression & Diagram Bridge**:
  - Moved heavy LZMA decompression of KaTeX, Mermaid, and PlantUML JavaScript bundles off the main UI queue to `DispatchQueue.global(qos: .userInitiated)`, eliminating UI stutters when loading diagram-rich documents.
  - Replaced synchronous JavaScript evaluation with `callAsyncJavaScript` with `await window.__mdvuRenderDiagrams?.()`, ensuring WebAssembly/Mermaid rendering completes before declaring render completion or capturing snapshots.
- **Shared Memory Diagram Cache**:
  - Unified in-memory diagram SVG cache across all open windows with a shared `NSCache` instance capped at 16 MB.
- **Universal Binary Flag Synchronization**:
  - `build-universal.sh` now consumes release compilation flags directly from `Makefile` (`print-release-flags`), guaranteeing matching optimization levels across native and universal builds.

### Fixed
- **Window Expansion on Navigator Toggle**:
  - Replaced Auto Layout constraints on `split` with frame-based bounds and autoresizing masks (`split.frame = dropView.bounds`, `autoresizingMask = [.width, .height]`), eliminating AppKit fitting-size accumulation that previously caused the window to expand horizontally beyond the screen boundaries.
- **Clean Pane Removal & Subview Stretching**:
  - Added `split.adjustSubviews()` upon closing the navigator or sidebar pane, ensuring the remaining views immediately and smoothly reclaim 100% of the window width without leaving empty residual view space.
- **Search & Heading Anchors Unicode Hygiene**:
  - Fixed Unicode string-length distortion in text search by replacing `toLocaleLowerCase()` with Unicode-aware regular expression (`RegExp(..., 'giu')`) coordinates, accurately highlighting matches in international text (e.g. Turkish `İstanbul`).
  - Guaranteed unique heading anchor IDs via duplicate detection set in `app.js`, eliminating ambiguous anchor navigation for identically named headings.
- **File Watcher Reconnection & Recovery**:
  - `FileWatcher` indefinitely re-arms on `.main` queue every 250 ms until replaced or renamed files reappear, surviving delayed atomic saves and delivering modification events without dropping watch descriptors.
- **Window Controller Lifecycle & Teardown Protection**:
  - Added idempotent `isTornDown` guard and `renderGeneration == generation` validation in `DocumentWindowController`, stopping background work, cancelling pending find operations, and dropping WebKit navigation delegates upon window closure.
- **Fenced Code TOC Literal Protection**:
  - Enclosed GitLab TOC processing in `CodeFenceScanner.process` to ensure `[TOC]` or `[[_TOC_]]` inside code blocks remain literal examples and are not transformed into HTML placeholders.
- **Navigation History Scroll Ratio Synchronization**:
  - Added `recordScrollRatio(_:at:)` to record scroll positions into explicit history indices, preventing delayed scroll capture callbacks from pushing duplicate history entries.

## [0.3.2] - 2026-09-11

### Added
- **Automatic Dialect Option & Document State Reset**:
  - Added `Automatic` option to `View → Dialect` menu, allowing dynamic frontmatter and comment directive detection while retaining menu fallback.
  - Switching or opening documents now automatically resets manual dialect overrides to the document's detected default, unless `--dialect` was explicitly passed via CLI.

### Changed
- **Linear Callout Scanner & Pipeline Throughput**:
  - Replaced regular expressions in callout block processing with linear bounded scans and literal string matching, reducing callout postprocessing time by ~8.5x.
  - Pipeline throughput boosted to **16.5 – 52 MB/s** (~52 MB/s on standard documentation, ~16.5 MB/s on rich multi-extension fixtures).
  - Optimized extension pre-checks with hardware-accelerated `FastScan.count(..., atLeast:)` using SIMD `memchr`, skipping heavy sub/superscript and math passes when fewer than 2 delimiter tokens exist.
  - Admonition line parser handles CRLF (`\r\n`) line breaks cleanly without premature block termination.
- **Documentation & Benchmark Comparison**:
  - Replaced compiler flags and N/A entries in `README.md` with a realistic 3-column benchmark comparing `mdvu` against real-world native viewers ([MacDown](https://macdown.uranusjr.com/), [mdv](https://www.mowglii.com/mdv/)) and Electron applications ([Typora](https://typora.io/), Obsidian).

### Fixed
- **CriticMarkup Tooltip Attribute Escaping**:
  - Escaped user comment text in `CriticMarkupExtension` tooltip attribute (`HTML.escapeAttribute`) to prevent HTML attribute breakouts.
- **Obsidian 4-Backtick Fence Handling**:
  - Added fence length and character tracking to prevent 4-backtick code blocks (` ```` `) from being prematurely terminated by inner 3-backtick sequences (` ``` `).
- **Window Title Markup Leaks**:
  - Document title extraction from `<h1>` elements now strips nested HTML tags and decodes entities, preventing raw markup from leaking into the macOS window title.
- **Entity Unescaping with Standalone Ampersands**:
  - Fixed pointer-advancing logic in `HTML.unescape` when standalone ampersands are present without valid entity codes.

## [0.3.1] - 2026-09-11

### Added
- **Application Menu Dialect Switcher (`View → Dialect`)**:
  - Integrated `Dialect` submenu in macOS View menu offering:
    - `Generic (CommonMark)`
    - `GitHub (GFM)`
    - `Obsidian`
  - Active dialect displays checkmark state (`NSControl.StateValue.on`).
  - Selecting a dialect immediately re-renders the document and preserves scroll ratio.
- **Automated Dialect Detection (YAML Frontmatter & Directives)**:
  - Added `MarkdownDocumentDirective` parser that scans:
    - YAML frontmatter keys: `dialect`, `markdown-dialect`, `markdown_dialect`, `mode` (supporting `obsidian`, `github`, `gfm`, `generic`, `commonmark`).
    - Top-of-file HTML comment directives (e.g. `<!-- dialect: obsidian -->`, `Run: mdvu --dialect obsidian`, `Open in Obsidian dialect`).
  - Dynamic hierarchy: explicit CLI `--dialect` and explicit user menu selection override document directives; default `.generic` allows document directives to activate automatically.
- **Preservation of Raw `<style>` Elements**:
  - `<style>...</style>` blocks in Markdown are preserved during sanitization instead of being escaped as literal text, allowing custom single-page layouts, showcase templates, and responsive stylesheets to render as intended.
  - `<script>` elements and event handler attributes remain strictly disarmed.
- **Showcase Fixture & High-Resolution Snapshot**:
  - Added `test-onescreen.md` fixture validating multi-column card presentations, native MathML, embedded base64 wiki-embeds, and diagram pipelines.
  - Added `Tests/Snapshots/MDVu.jpg` high-resolution showcase screenshot linked in `README.md`.

### Changed
- **Compiler Intermediate Hygiene**:
  - Thin LTO `.bc` bitcode files generated during release and benchmark compilation are isolated inside `Tests/` and ignored by git, eliminating root-level workspace clutter.
- **Temporary Render Lifecycle**:
  - Unique PID-scoped temporary directory for rendered HTML documents with automatic cleanup on document close and application shutdown.

## [0.3.0] - 2026-09-10

### Added
- **Native LaTeX Formula Support (KaTeX + WebKit MathML)**:
  - Full offline rendering for inline (`$...$`) and display (`$$...$$` and ````math````, ````latex````, ````katex```` blocks) mathematical formulas.
  - Translated client-side via embedded LZMA-compressed KaTeX engine (~64 KB) into native WebKit MathML Core markup.
  - 100% offline with zero font download delays, dark/light theme integration, and crisp Retina scaling.
- **Hardware-Vectorized FastScan**:
  - Replaced Swift `String.contains("...")` pre-checks with POSIX `memchr` and `memmem` byte-matching routines.
  - Bypasses grapheme cluster normalization on multi-megabyte documents, delivering a **30x–800x** speedup in extension pre-checks.
- **Linear $O(N)$ Streaming Math & Code Fence Scanner**:
  - Single-pass cursor scanning that natively skips inline code spans (`` `...` ``) and escaped backslashes (`\$`) without token replacement arrays.
  - Streaming `CodeFenceScanner` replaces memory-heavy string splitting for fenced code blocks.
- **Startup Pipelining (`EagerDocumentLoader`)**:
  - Detached background reading and parsing launched immediately upon CLI invocation, running concurrently with AppKit runloop and window initialization.
  - Continuous WebKit prewarming keeps subsequent document windows instant.
- **Zero-Leak Memory & Lifecycle Hygiene**:
  - `WeakScriptMessageHandler` trampoline breaks the hidden `WKUserContentController` retain cycle.
  - Decoupled background rendering in `DocumentWindowController` captures only immutable `MarkdownPipeline` state, eliminating controller retain across background parse tasks.
  - Deterministic `tearDown()` and `FileWatcher.invalidate()` cancel GCD dispatch sources, debounce timers, and close file descriptors immediately upon window close.
  - `DiagramCache` memory cache bounded strictly to 16 MB.
- **Corporate & Non-Admin Installation**:
  - `make install` and Homebrew cask automatically detect write permissions on `/Applications`, installing without `root` or falling back seamlessly to `~/Applications`.
- **GitHub Actions CI Pipeline**:
  - Automated continuous integration on native Apple Silicon `macos-14` (M1) runners with Xcode 16.
  - Validates full test suites, release builds, binary stripping and sizes, streaming throughput benchmarks, universal lipo binaries, and artifact generation.
- **Full Fixture Coverage & Torture Testing**:
  - Audited and activated 100% of test fixtures in `Tests/Fixtures/`: `test-light.md` (109 KB), `test-medium.md` (174 KB), `test-complete.md` (228 KB), and `test-heavy.md` (1.65 MB).
  - Added torture test verifying `test-heavy.md` (13,916 lines, 324 Mermaid diagrams, 1,100 headings, multi-script Unicode) parses end-to-end in **0.35 seconds**.
  - Expanded `test-complete.md` with sections 19–23 covering 120 content-cases: formulas inside tables, blockquotes, callouts, CriticMarkup, false-positive currency protection, and isolated security fixtures (`Tests/Fixtures/runtime/`).
  - Programmatic verification suite (`testAllMathCasesInFixture`) asserting all 42 LaTeX formula cases.
  - Extended math code fence scanner to support CommonMark tildes (`~~~math`) and multi-backtick (````math````) fences with variable indentation.
  - Unit and integration suite expanded to **43 tests** executing in **< 0.8 seconds** with **> 92% line coverage** on core rendering modules.

### Changed
- **Compiler Optimization**:
  - Updated release build configuration to `-O -cross-module-optimization -disable-reflection-metadata -disable-reflection-names -dead_strip -dead_strip_dylibs`.
  - Stripped single-arch binary is **638 KB**; entire `.app` bundle is **3.3 MB** (including KaTeX, Mermaid, PlantUML).
- **Throughput & Latency Gains**:
  - Parsing throughput boosted from 3.0 MB/s to **14.3+ MB/s** (~4.8x faster on large documents; 1 MB in 70 ms, 25 MB in 1.77 s, 44 KB real-world documents in 4.97 ms).

## [0.2.0] - 2026-09-05

### Added
- **Ultra-Fast Native Architecture**: Built with pure AppKit and WebKit. Zero Electron, zero Node runtime, zero telemetry, and 100% offline. Cold start in ~150 ms, first paint in ~300 ms, with an ultra-compact **3.2 MB** app bundle (**4.2 MB** Universal, **~2.2 MB** compressed release archive). Stripped Mach-O binary is **572 KB**.
- **High-Throughput Markdown Engine**: Powered by Apple/GitHub's reference `cmark-gfm` with full CommonMark and GitHub Flavored Markdown support (tables, task lists, autolinks, and strikethrough). High throughput of **4.5+ MB/s** (~35 ms for 4,600+ line documents).
- **Comprehensive Markdown Ecosystem Support**:
  - **Obsidian**: Callouts (`[!NOTE]`, `[!TIP]`, `[!WARNING]`, `[!DANGER]`, `[!CAUTION]`, `[!INFO]`, `[!SUCCESS]`, etc.), expandable/foldable callouts (`[!...]+` / `[!...]-`), `[[wikilinks]]` with aliases and block references, and media embeds (`![[embed]]`).
  - **Admonitions & Containers**: MkDocs syntax (`!!!`, `???`, `???+`) and Docusaurus/VuePress colon containers (`:::note`, `:::tip`, `:::warning`, `:::danger`, `:::`) mapped cleanly to native callouts.
  - **CriticMarkup**: Full editorial review syntax for additions (`{++add++}`), deletions (`{--del--}`), substitutions (`{~~old~>new~~}`), highlights (`{==mark==}`), and reviewer comments (`{>>comment<<}`).
  - **Subscript, Superscript & Underline**: `~sub~` (strictly guarded against GFM `~~strikethrough~~`), `^sup^`, and `^^underline^^`.
  - **GitLab Markdown**: Table of Contents tokens (`[[_TOC_]]` and `[TOC]`).
  - **YAML FrontMatter**: Extracted into clean, readable document metadata tables.
  - **Safe HTML & XSS Prevention**: Built-in `tagfilter` disarming malicious elements while preserving presentation tags (`<details>`, `<summary>`, `<b>`, `<u>`, `<sub>`, `<sup>`).
  - **Code Fence Protection**: `CodeFenceProtector` shields all 3-backtick, 4-backtick, and tilde blocks from transformation.
- **Offline Diagrams (Mermaid 11.17.2, ZenUML 0.2.3 & PlantUML 1.2026.7)**:
  - Bundled Mermaid 11.17.2 supporting all standard and beta grammars (including all five C4 models, fishbone, swimlanes, and ZenUML sequence diagrams).
  - Bundled PlantUML Core 1.2026.7 with WebAssembly Graphviz (Viz.js 3.24.0) via TeaVM—100% offline with zero Java requirement, supporting both ````plantuml`` and ````puml`` code fences.
  - Frame-budgeted diagram batching (16 ms time slices) preventing UI lockup on documents with hundreds of diagrams.
  - Automatic error recovery and syntax resilience (including unquoted hyphen handling in `requirementDiagram`).
  - On-demand lazy decompression and SHA-256 SVG disk caching.
- **Standardized 120 FPS Zoom Subsystem**: Compound `[-][ 100% ][+]` toolbar control featuring:
  - Smooth, real-time continuous trackpad pinch (`.magnify`) via hardware-accelerated CoreAnimation layer scaling.
  - Magnetic snapping ($\pm 2.5\%$) eliminating jitter and presentation rounding errors (e.g. `201%` $\to$ `200%`).
  - Bounce-back settling engine via trailing spring timers (50 ms, 150 ms, 300 ms) ensuring clean return to exact 1.0 (100%).
  - Discrete 10% stepping with automatic snapping from fractional gesture levels.
  - Manual percentage input field bounded strictly between **10%** and **500%**.
  - Double-click to instantly reset zoom to 100% (`⌘0`).
  - Persistent window zoom across document reloads, navigation history, and link jumps.
- **Document Titlebar Quick-Open**: Click directly on the filename in the window title to summon an `NSOpenPanel` modal sheet to switch files or folders within the current window, while preserving macOS proxy icon dragging and `⌘-click` folder hierarchy popups.
- **Two-Finger Navigation & Content Panning**: Intelligent trackpad gesture routing—two-finger horizontal swipes navigate Back and Forward when history is available, and automatically transition to smooth horizontal panning when zoomed in (`> 105%`) over wide tables and code blocks.
- **In-Page Search (`⌘F`)**: Instant keyword search with live match counters, highlighting, and smooth cycling (`⌘G` / `⇧⌘G`).
- **Full Width Mode (`⇧⌘W`)**: One-key toggle between readable typographic measure (920px max-width) and fluid edge-to-edge layout.
- **Atomic File Watching**: Live automatic reload on document save, supporting atomic file replacements in Vim, Xcode, and VS Code while preserving scroll position.
- **Headless PNG Snapshot (`--snapshot`)**: Fast command-line renderer for automation and visual regression testing.
- **Homebrew Cask Distribution**: Prepared automated tap packaging for `stpork/homebrew-tap` (`Casks/mdvu.rb`).
