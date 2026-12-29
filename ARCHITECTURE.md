# Architecture of mdvu

`mdvu` is a Markdown viewer for **macOS** and **Windows** with a shared **Rust core** (`mdvu-core`). AppKit provides the macOS controls; Windows uses a native Win32 frame and menus with document controls inside WebView2. Both render the document through the system browser runtime.

---

## 1. Architectural Philosophy

The application shares parsing, dialect handling, reader JavaScript/CSS and offline engines across platforms. Platform hosts implement window management, menus, shortcuts, file access and browser integration. No Electron or Node.js runtime is bundled; browser processes still contribute to GUI memory use.

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                       mdvu-core (Rust Workspace)                            │
│  • Dialect Pipeline: Obsidian, MkDocs, Docusaurus, CriticMarkup, Math, TOC  │
│  • High-Throughput Parser: pulldown-cmark + GFM (tables, tasks, footnotes)  │
│  • Embedded Offline Engines: Mermaid, PlantUML (TeaVM/Wasm), KaTeX (Brotli)   │
│  • SIMD byte scanning and borrowed unchanged text (memchr, memmem)          │
│  • C-ABI FFI Layer: mdvu_render_to_html, mdvu_document_get_toc_json, etc.   │
└──────────────────────┬───────────────────────────────┬──────────────────────┘
                       │                               │
                       ▼                               ▼
        ┌─────────────────────────────┐ ┌─────────────────────────────┐
        │   macOS Native UI (Swift)   │ │  Windows Native UI (Rust)   │
        │ • Pure AppKit & WebKit      │ │ • Native Win32 & WebView2   │
        │ • 3-Pane Split & OutlineView│ │ • Evergreen Edge Runtime    │
        │ • macOS Trackpad Gestures   │ │ • DWM Dark Window Frames    │
        │ • Native Titlebar & Proxy   │ │ • Live File Watcher (Notify)│
        │ • App bundle + shared core  │ │ • Standalone executable    │
        │ • Lazy diagram renderer     │ │ • Lazy diagram renderer    │
        └─────────────────────────────┘ └─────────────────────────────┘
```

The shared core parses Markdown locally. The system runners measure native window creation, first content, cold diagram rendering, responsiveness, and process memory separately.

---

## 2. Cross-Platform Core Subsystem (`src/core`)

The core repository logic lives in `src/core` and is shared across all frontends:

### A. High-Throughput Markdown Parsing & GFM
* Powered by `pulldown-cmark`, an event-driven pull-parser. HTML output and dialect transforms allocate storage as needed.
* GFM extensions: tables, strikethrough, autolinks, task lists, and footnotes.
* Strict GFM Security Tagfilter: disarms malicious `<script>`, `<iframe>`, `<textarea>`, `<title>`, `<xmp>`, `<noembed>`, `<noframes>`, and `<plaintext>` tags across block and inline HTML, while explicitly preserving user-defined `<style>` blocks per the MDVu specification.

### B. Dialect Preprocessing Pipeline
* **Obsidian**: Callouts (`[!NOTE]`, `[!TIP]`, `[!WARNING]`, `[!DANGER]`, etc.), `[[target|label]]` wikilinks, and `![[image.png]]` media embeds.
* **MkDocs**: `!!!`, `???`, and `???+` admonitions mapped directly to native callouts.
* **Docusaurus / VuePress**: `:::note[title]` containers.
* **CriticMarkup**: Inline revision syntax: `{++add++}`, `{--del--}`, `{~~old~>new~~}`, `{==mark==}`, `{>>comment<<}`.
* **Subscript & Superscript**: `~sub~`, `^sup^`, and `^^underline^^` without colliding with GFM `~~strikethrough~~`.
* **Math / LaTeX**: Linear O(N) scanner for `$inline$` and `$$display$$` math expressions.
* **GitLab TOC**: `[[_TOC_]]` and `[TOC]` placeholder generation.
* **YAML FrontMatter**: Structured conversion into a clean document metadata table.

### C. Embedded Offline Diagram & Math Engines
All engine assets use **Brotli** (quality 11, window 24). Windows and default Cargo builds embed them in the core. Packaged macOS release builds use `bundle-assets` and keep one copy in `Contents/Resources`, shared by the ARM and Intel code slices:
* **Mermaid 13.0.0 with ZenUML, layout-elk 13.0.0 and elkjs 0.12.2** (`mermaid.br`, ~1.04 MiB): Sequence, flowchart, class, state, ER, Gantt, mindmap, C4, architecture, JSON and ZenUML sequence diagrams.
* **PlantUML Core 1.2026.10 + Viz.js 3.32.0** (`plantuml.br`, ~1.18 MiB): Offline TeaVM/Viz.js execution with Graphviz 16.1.3, bundled PlantUML themes, C4-PlantUML 2.14.0 and ArchiMate 3.2.2. PlantUML and direct DOT share the same Viz.js instance.
* **KaTeX 0.19.2 MathML Engine** (`katex.br`, ~62 KiB): Converts LaTeX input to MathML that the reader's browser engine lays out.
* **Diagram caching.** Both hosts reuse the 0.7.0 key layout. The core hashes the SVG format and runtime manifest once, then clones that state for each of four rounds covering the renderer, source and theme. Compatible app releases retain existing entries. An updated manifest invalidates all diagrams. Bump `SVG_CACHE_FORMAT` for incompatible changes to rendering, theme handling or SVG sanitization.
* **First diagram on macOS.** Once the reader reports its first content, the host prepares the isolated renderer for an uncached diagram in the first 2 KiB of article HTML when opening at the top. The normal visibility observer still submits the job. The idle timeout also applies to an unused renderer.
* **Runtime startup**: decode concurrently with native worker creation, then inject the direct runtime source and first job in one call. macOS uses the system libcompression Brotli decoder. Windows and Linux builds of the core use `brotli-decompressor` 6.4.2. Both decoders bound output to the expected length plus one byte and require the decoded length recorded in the manifest. Repository checks validate the compressed file hashes. Standalone HTML embeds only the needed engines through an escaped loader.
* **Native diagram isolation**: macOS shares one lazy, nonpersistent renderer WebView between document windows. Windows uses an isolated renderer origin within the same WebView2 environment, sharing its browser and GPU. Jobs run serially, obsolete work is cancelled, each job has a 30-second deadline, and the renderer is released after five idle seconds. Diagram engines never enter the reading document. Standalone HTML retains its browser fallback.
* **Reading and search.** The active document keeps searchable text runs. Searching a long article counts every match and decorates a window of up to 128 hits. Diagram text is indexed in a detached template. Only the current search result can force an offscreen SVG into the reading DOM. An article change releases pending jobs and disconnects observers.
* **Cache limits.** The native hosts reject SVGs over 10,000,000 UTF-8 bytes before enqueueing. RAM entries share immutable strings. A background sweep runs on first publication and after approximately 8 MiB of new data. It considers only recognized SVG cache keys, uses available access and modification times, and removes old entries to target 128 MiB and 90 days. The disk target is a soft limit between sweeps.
* **Native policies.** Run `python3 scripts/generate-reader-policy.py` after changing `scripts/reader-policy.json`. The generated constants cover supported extensions and zoom limits. File associations and both implementations are checked against the policy. Windows also accepts plain text in the file picker.
* **Delivery.** Windows sends the rendered article before scanning the vault. Each result carries a generation. The host commits history after a successful WebView callback. Failed deliveries retry once in the same shell while the generation is current, preserving the selected folder, reader controls and scroll history. The shell reads one serialized bootstrap object and uses `src/windows/src/shell.js` and `shell.css`. On macOS, `DocumentLoadState` rejects stale completions and rate-limits recovery after process termination.
* **Regression checks**: both native CI jobs render every Markdown fixture. The heavy document and diagram catalogue also receive forward/backward checks for visible SVGs before zoom. Separate runs verify the catalogue, dependency upgrades and PlantUML standard library fixtures. Both hosts load `tests/ui/content-policy.json` for diagram IDs, required labels and expected local image and math failures. Timer mode checks correctness and renderer cleanup. The system runners' default mode measures animation frames while scrolling and zooming during cold rendering. macOS fullscreen tests wait for AppKit's transition completion.
* **Large code blocks**: line groups keep their original text and fixed-height placeholders. The same visibility observer bounds font shaping to the viewport plus 400 px on both platforms, including WebKit versions without `content-visibility`. This avoids the browser overscan growing into a large Unicode corpus at small zoom factors. Hidden groups reference their original text for accessibility; selection/copy and print expose the complete code. This prevents a Unicode corpus from monopolizing the reading process on the first zoom. Regression checks preserve text, selection, search, and repeated initialization.
* **Deferred geometry and headings**: initial diagram discovery registers the existing intersection observer without reading every diagram rectangle. This lets the browser establish offscreen layout containment before geometry is requested. Heading text has its own containment span so zoom/reflow can skip offscreen glyph shaping while the heading ID, original markup and outer anchor remain usable. The outer anchor is positioned outside text flow so its float cannot pull offscreen headings back into text layout. Headings and strong text use the standard 700 weight to avoid the fallback-font cost observed with the intermediate 680 weight. Diagram, code and highlighting observers use the reader scrollport as their root, created after the shell exists. Enter callbacks trust the post-layout intersection snapshot: a second geometry read can refine deferred layout and discard the only notification. Retention callbacks batch current bounds before removing SVGs; mounting re-arms retention so a delayed enter cannot retain offscreen DOM indefinitely. Reading-position corrections run after layout through the existing resize observer. Re-observing the scroller tracks deferred position changes even without a resize; input cancels the bounded task.
* **Shared application UI**: `assets/sidebar-policy.json` defines TOC widths, row height, indentation, text size, initial expansion threshold, and the navigator's initial width for both frontends. Both TOCs expose a hierarchy with disclosure controls, truncated labels with full titles, and keyboard navigation. The Windows outline uses ARIA tree semantics; macOS uses `NSOutlineView`.
* **Release optimization.** The Rust core uses O3, LTO and one codegen unit. Cargo optimizes `regex-syntax` for size. Windows packaging applies the additional package overrides in `scripts/windows-release.toml`. macOS builds use Swift `-Osize` and Universal bundles share one copy of `app.js` and `markdown.css` between CPU slices. AppKit's split-view delegate assigns window-size changes to the document, preserving panel widths without a resize polling loop.
* **Platform conventions**: AppKit owns the macOS title bar, toolbar, menus, search control, and window management. Windows retains its standard Win32 title bar and menu, with equivalent document controls below them. Shortcuts use Cmd on macOS and Ctrl/Alt/F-keys on Windows. Icons share meanings and placement while retaining platform rendering; window controls and system menus are not imitated.

### D. C-ABI Foreign Function Interface (`src/core/include/mdvu_core.h`)
* Stable C-ABI interface for language interop:
  * `mdvu_version()`: Returns engine version string.
  * `mdvu_render_to_html(...)`: Renders markdown to HTML, returning an opaque `MdvuDocument*`.
  * `mdvu_document_get_html()`, `mdvu_document_get_body()`, `mdvu_document_get_title()`, `mdvu_document_get_toc_json()`.
  * `mdvu_document_free()`: Safely deallocates the document.
* Documents own their NUL-terminated `CString` fields in `ffi.rs`; `assets.rs` owns the shared runtime strings. Borrowed pointers remain valid until their owning document is freed, or for the process lifetime for shared assets.

---

## 3. macOS Native Application (Swift + AppKit)

The macOS frontend preserves 100% of the hand-crafted AppKit user experience:

* **3-Pane Split View Coordinator**:
  * Left: Table of Contents (`TOCOutlineView`).
  * Center: Hardware-accelerated `WKWebView` viewport.
  * Right: Unified File & Vault Navigator (`VaultNavigatorView`) with Tree / List modes and automatic `.obsidian` / `.git` root detection.
* **Native Trackpad & Zoom Engine**:
  * Fluid pinch-to-zoom (`.magnify`), smart magnify (`.smartMagnify`), horizontal pan vs. swipe navigation conflict resolution, and magnetic $\pm 2.5\%$ snapping.
  * Compound toolbar control `[-][ 100% ][+]` with persistent `targetPageZoom` surviving document navigation.
* **Native Titlebar & Proxy Icon**:
  * Filename quick-open waits for `NSEvent.doubleClickInterval` and is cancelled by another click, dragging or loss of focus. A filename double-click invokes native window Zoom. Toolbar controls and the `⌘-click` path menu keep their own mouse handling; blank titlebar double-clicks follow the system preference, with native Zoom/Minimize fallback when the unified toolbar consumes the event.
  * Standard Services, Hide, Window → Minimize / Zoom, and View → Full Screen commands use AppKit actions. Saved normal and expanded frames rebuild AppKit's zoom user state after first presentation; restoring only an expanded rectangle would leave Zoom unable to shrink the window. Showing an existing document preserves its current position.
* **Swift FFI Bridge (`MdvuCoreBridge.swift`)**:
  * Dynamically loads `libmdvu_core.dylib` using safe scoped C-string closures (`withOptionalCString`), completely eliminating dangling pointers.
  * Successful documents and error pages share the in-place reader loader. Reusing the reader retains its math runtime; a full WebView navigation clears runtime state before loading a replacement.
  * Markdown processing, dialect rules and diagram cache storage use the same Rust core as Windows. The native host reports a missing or incompatible core instead of maintaining a second parser.

---

## 4. Windows Native Application (`src/windows`)

The Windows frontend is a lightweight standalone binary leveraging native Win32 controls and the Evergreen WebView2 runtime:

* **WebView2**: Uses the installed Microsoft Edge WebView2 runtime and reports a missing runtime with a download link. Its profile lives in `%LOCALAPPDATA%\MDVu\WebView2` (or the explicit `WEBVIEW2_USER_DATA_FOLDER` override), outside the release directory. Packaging removes obsolete adjacent profiles and archives only the four release files.
* **Single Executable**: Produces `mdvu.exe` with embedded offline diagram engines; packaging records the built executable's size and checksum.
* **Native Win32 Chrome**:
  * **Window themes**: Tao owns native caption theming from window creation through theme changes. `system` follows Windows; explicit light/dark preferences use the same window API. No competing DWM override is applied.
  * **Win32 menus**: Native `File`, `Edit`, `View`, `Go` and `Help` menus; the reader toolbar and sidebars are WebView2 content.
* **Live File Watcher**:
  * Powered by `notify`, monitors the document's parent directory with atomic save tracking (surviving file replacements and renames by editors like VS Code, Notepad++, and Vim).
  * Trailing debounce (150 ms) reloads the view while seamlessly preserving the user's vertical scroll ratio.
* **Local links**: The reader decodes the file path and fragment separately and sends structured JSON to the native host. A decoded `#` or `%` in a filename is never reparsed as a URL delimiter.
* **Shortcuts & Shell Integration**:
  * `Ctrl+O`: Native open file dialog (`rfd`).
  * `Ctrl+R` / `F5`: Reload preview.
  * `Ctrl++` / `Ctrl+-` / `Ctrl+0`: Zoom in, zoom out, reset zoom.
  * `Ctrl+B`: Toggle Table of Contents sidebar.
  * `Ctrl+Shift+O`: Open a folder or vault.
  * `Ctrl+Shift+D`: Toggle File Navigator; `Ctrl+Shift+W`: toggle Full Width.
  * `F11`: Borderless fullscreen mode.

---

## 5. GUI and Headless CLI Entry Points

Each platform uses the same frontend executable for GUI and CLI. The macOS bundle also contains the Rust shared library and resources; Windows links the core into its executable:
* **Interactive Mode (GUI)**: Finder, Explorer and CLI invocations such as `mdvu document.md` or `mdvu diagram.puml` open the native reader. The supported [diagram extensions](README.md#offline-diagrams) participate in platform file registration, Open dialogs, drag and drop, local links and the file navigator.
* **Headless Mode (CLI)**: `-o`, `--stdout`, `--toc`, stdin `-` or `--benchmark` skip GUI creation and use the shared Rust pipeline. The TOC command collects headings without creating HTML or resolving diagrams. Successful commands exit with code 0 and read, render and write failures exit nonzero. `--standalone` is an export modifier, not a headless trigger by itself. macOS `--snapshot` captures the rendered application window and requires an unlocked desktop. It waits for the current document and gives layout and visible diagrams a bounded preparation period before capture.
* **Windows Console Integration (`AttachConsole`)**: On Windows, the binary is compiled with `windows_subsystem = "windows"` to ensure clean launches from File Explorer without terminal flashing. When CLI flags are detected, it dynamically calls Win32 `AttachConsole(ATTACH_PARENT_PROCESS)` to pipe standard I/O directly to the caller's console (Windows Terminal, PowerShell, Git Bash, cmd).

```sh
# Render markdown to standalone HTML with embedded offline diagrams
mdvu document.md -o output.html --standalone

# Stream from stdin to stdout
cat notes.md | mdvu - --stdout > output.html

# Extract Table of Contents as JSON
mdvu document.md --toc
```

---

## 6. Build & Packaging Architecture

### A. macOS
* **Makefile Targets**:
  * `make app`: Builds native macOS `.app` bundle.
  * `make universal`: Builds dual-architecture `arm64` + `x86_64` bundle.
  * `make archive` creates test ZIPs and a DMG with SHA-256 sidecars.
  * `make signed-archive` signs every library and app with Developer ID, submits the apps and disk image to Apple, staples the tickets and verifies Gatekeeper. The final archives, checksums and Homebrew cask go in `dist/signed/`. Use the certificate fingerprint in `MACOS_SIGN_IDENTITY` and a Keychain profile in `NOTARY_PROFILE` (defaults to `mdvu-notary`). For a pending submission, run `scripts/sign-macos.sh --resume`.
  * `make test`: Runs the native Swift regression suite against the shared Rust library.
* **Unified Script**:
  * `./build.sh app` / `./build.sh universal` / `./build.sh archive` / `./build.sh test`
  * `./build.sh check`: Runs shared Rust, Swift and visual reference checks.
  * `./build.sh windows`: Cross-compiles the Windows x64 portable ZIP from macOS/Linux; native PowerShell packaging builds MSI as well.

### B. Windows
* **PowerShell**: `.\build.ps1` (or `.\scripts\build-windows.ps1`):
  * `.\build.ps1`: Builds release and packages the Windows x64 MSI, portable ZIP, SHA-256 sidecars and package-manager submission templates. MSVC packages use static CRT and WebView2 loader linkage. GNU packages include the matching loader DLL. CI checks the MSVC imports.
  * `.\build.ps1 test`: Runs Rust workspace test suite.
  * `.\build.ps1 release`: Compiles optimized release binaries.
* **Command Prompt**: `build.cmd` (`build.cmd`, `build.cmd release`, `build.cmd test`).
* **WiX toolchain**: `scripts/build-windows.ps1` caches the pinned WiX 7.0.1 x64 MSI in `target`. Every build verifies the SHA-256 and extracts the CLI and matching UI extension into a fresh staging directory, removed after use. The project uses the accepted WiX 7 EULA (`-acceptEula wix7`), with no global WiX or .NET tool installation.
* **MSI scope**: One dual-purpose MSI supports Program Files for all users and `%LOCALAPPDATA%\Programs\MDVu` for the current user without elevation. Directory assignments run before MSI costing. The interactive scope selection updates the destination. Shortcut and registry commands reference the installed `[#MdvuExe]`. Markdown and diagram Open With registrations use the selected user's or machine's registry scope. Finish sends an explicit `EndDialog` event.

### C. Continuous Integration (`.github/workflows/`)
* **Shared workflow (`ci.yml`)**: Linux tests the Rust core. macOS runs Swift/core tests and coverage, native fixture correctness checks, release and universal builds. Windows parses all PowerShell scripts, runs workspace tests and coverage, native fixture correctness checks, CLI checks, release packaging and full MSI install/Finish/launch/uninstall tests for elevated and non-elevated scopes. The latter loads a temporary standard account's profile through secondary logon and resolves its profile environment by token SID, without relying on inherited administrator paths, Task Scheduler's batch-logon policy or an administrator's filtered token. An explicitly configured private WebView2 runtime is staged as a test dependency for that account; it is not included in the application packages. Linux additionally checks repository hygiene, documentation links, release metadata, installer authoring and renderer integrity. Hosted fixture tests use timer mode; physical desktop measurements use the default system runners.

  The disposable Windows CI VM temporarily permits unmanaged MSI installations for the standard-user test and restores its original `DisableMSI` policy afterward. This is test-host setup; the application and installer do not change machine policy. Failed installer reports are saved even when cleanup also fails.

* CI builds, tests and uploads artifacts. Developer ID and App Store distribution signing run on the local Mac. The workflow has read-only repository permissions and receives no signing credentials. Pushing a tag alone does not publish a release.

### Publishing a release

Use a clean `develop` branch with a successful push CI run for its exact commit. On the release Mac, use the local Developer ID Application certificate, the fingerprint in `MACOS_SIGN_IDENTITY` or `~/.appstoreconnect/mdvu/signing-identity`, and the local notarytool Keychain profile (`NOTARY_PROFILE`, default `mdvu-notary`). The Mac App Store package uses its own distribution identities and provisioning profile via `scripts/package-app-store.sh`.

Before publishing, fetch the remote branches and fast-forward local `main` to `origin/main`. The helper refuses a divergent or outdated local `main`; merge any new mainline changes into `develop` and rerun CI before releasing.

```sh
./build.sh publish         # Download and validate all six CI packages; preview only
./build.sh publish --yes   # Sign and notarize locally, tag, publish and refresh Homebrew/site
```

Use `python3 scripts/set-version.py X.Y.Z` to update `version.txt`, `Info.plist`, both Rust package versions and `Cargo.lock` together, then update the matching `CHANGELOG.md` section before pushing the release candidate. CI checks that these versions agree. The release helper never replaces an existing tag or public release. The helper verifies all six CI packages and signs the three macOS apps locally. It obtains and staples Apple's notarization tickets for the apps and disk image. Only the signed output and the tested Windows artifacts enter the release set. After verification, the helper fast-forwards `main`, tags the tested commit and runs `scripts/release-assets.py` locally. That script checks the uploaded draft before publishing it. A failed or incomplete upload stays a draft. `release-manifest.json` records the exact source commit, package sizes and hashes.

If Apple is still processing an upload or a draft upload fails, rerun `./build.sh publish --yes` from the same clean commit. The helper keeps the local notarization receipts and verified Mac packages under `dist/publish/<commit>/`. It can resume an unpublished release only for a matching tag. After publication, update any remaining channels from the published files without moving the tag.

Each release also includes identical package copies with stable names, such as `mdvu-macos.dmg` and `mdvu-windows-x86_64.msi`, and matching SHA-256 sidecars. Clients following the newest release can use `/releases/latest/download/<stable-name>`. The website binds installer links to the version shown on the page. Versioned package names, tags and historical download URLs are retained. Stable copies are prepared and verified with the draft before publication.

The helper then updates Homebrew from the published cask, refreshes the website release metadata, and increments the development minor version. The website needs no source edits for new releases; its deployment workflow verifies the release metadata and generates tagged download URLs. If tagging manually, dispatch **Deploy MDVu website** after successful publication and update Homebrew using the published `mdvu.rb`. Website measurements name their own tested revision; they are not silently relabelled as measurements of a new release.

### Updating embedded renderers

Ordinary builds consume the committed bundles and need no npm install. Linux CI rebuilds them using Node 26.15.1 and npm 12.2.3 and compares the Brotli files and manifest byte for byte. To rebuild them, use Python 3.11+, Node.js 22.22.2+ on the 22.x line, 24.15+ on the 24.x line or 26+, and the npm version in `scripts/runtime-assets/package.json`. Run `python3 scripts/update-renderer-assets.py` with that npm on your PATH. The script runs `npm ci` in `target/runtime-assets` using the committed lockfile. It bundles browser-only IIFEs with upstream license comments and writes Brotli archives with the Node.js encoder (quality 11, lgwin 24). The manifest records versions, sizes and SHA-256 hashes.

Mermaid 13 includes ZenUML. The bundle registers the separate ELK layout loaders before it exposes Mermaid to the native worker or HTML export. The npm override selects the same elkjs version throughout the bundle. After changes, run the renderer-integrity checks and native fixtures for ZenUML, compound ELK layout, JSON, Markdown labels and math.

To run the pinned npm without changing a system installation, use `npx --yes --package=npm@12.2.3 -c 'python3 scripts/update-renderer-assets.py'` from the repository root.

The shared PlantUML adapter expands the SVG viewport for regex, packet, Salt and Gantt output before caching. It accounts for negative caption coordinates and reserves a small edge for strokes and font descenders. In dark mode it also adjusts the default light group boxes in regex diagrams. Test this path with D051, D053, D057 and D091 in both themes.

Native acceleration uses `pulldown-cmark/simd` (runtime-detected SSSE3 on x86-64, with scalar fallback) and `memchr/std` (NEON on ARM64, runtime-detected AVX2/SSE2 on x86-64). Release binaries keep portable CPU baselines; they never require `target-cpu=native` or AVX2 globally. The upstream Viz.js WASM is scalar and has no opt-in SIMD feature.

Both hosts wrap standalone diagram input in a synthetic code fence, then use the shared Markdown parser. The parser converts `dot` and `graphviz` fences to `@startdot` blocks and adds a `zenuml` directive to ZenUML fences when needed before it computes SVG cache keys. Markdown parsing removes block quote markers around fences. The reader preserves `>` characters inside diagram source.

The PlantUML adapter is shared by the native renderer and standalone HTML. It resolves the opening directive after leading comments, supplies an `@startuml` wrapper for a bare UML body and routes DOT to the shared Viz.js instance. The rendering pipeline reports unsupported types and syntax errors before caching SVG. Bundled themes and the C4 and ArchiMate standard libraries work offline. `scripts/runtime-assets/stdlib-lock.json` records the library sources, licences and hashes. The [diagram guide](README.md#offline-diagrams) lists the available inputs and unsupported PlantUML families.

Reader Find uses Unicode 18.0.0 simple case-folding classes (statuses `C` and `S`). To regenerate the shared table, run `python3 scripts/update-unicode-case-folding.py` with the pinned Unicode data. The generator verifies the input hash and carries the Unicode license notice into `assets/app.js`.

### Source checkout and generated data

Start with the [development guide](AGENTS.md) for the commands to run after cloning.

The repository has one source root and one test root:

```text
src/core/          Shared Rust renderer and C ABI
src/macos/         Swift, AppKit and WebKit host
src/windows/       Rust, Win32 and WebView2 host
assets/            Shared CSS, JavaScript and compressed runtimes
tests/fixtures/    Shared Markdown fixtures and local assets
tests/macos/       Swift and WebKit regression tests
tests/ui/          Browser checks used on both platforms
tests/snapshots/   Reference images
packaging/macos/   macOS metadata and icon
packaging/windows/ MSI metadata and Windows branding
scripts/           Reproducible build, release and regression checks
```

Only application/build sources, locked runtimes, regression tests, fixtures, approved snapshots and human-readable documentation belong in Git. Build output is ignored under `.build/`, `target/` and `dist/`. Competitor apps, ad hoc comparison tools, raw JSON/video/screenshots and browser profiles remain local under `test-results/`. Native correctness runners derive catalogue cases directly from `tests/fixtures/test-diagrams.md`; a fresh checkout never needs local benchmark registries or results. Repository tests reject tracked downloads and generated diagnostics.

Rust sources use `cargo fmt` and pass Clippy with warnings denied, including the Windows-specific configuration. Shared reader behavior lives in `assets/`; host code owns platform integration. `make clean` removes Swift and Rust build products and `dist/`, while retaining local evidence.

`packaging/assets/` contains the README screenshot and source icons; `packaging/macos/` and `packaging/windows/` contain platform metadata and generated branding. To regenerate the Windows installer images, install Pillow and run `python3 scripts/generate-wix-bitmaps.py`. `--output <directory>` previews the two RGB bitmaps elsewhere. The same optional image library is used by the visual reference comparison; no image-processing library ships with the app.

### Native and repository verification

Repository checks require Python 3.11+ and Node.js. The Python suite discovers the JavaScript tests under `tests/ui/` and runs both CommonJS and ES modules. Visual reference checks and installer branding also require Pillow. A single checkout contains everything needed to run the application tests.

Run `python3 -m unittest discover -s tests -p 'test_*.py'` for repository, release, installer-authoring and runtime-integrity checks. Run `make check` and `make coverage` on macOS. `./build.sh check` also runs the visual reference checks (Pillow and an active desktop required). After `make app`, `python3 scripts/test-macos-system.py` opens every fixture in the native UI. On Windows, run `cargo test --workspace`, `./scripts/build-windows.ps1`, then `./scripts/test-windows-system.ps1` from an interactive user session. The UI runners save checks, timing, process samples and screenshots for every Markdown fixture, including nested runtime cases. For a clean Windows test machine, run `./scripts/test-windows-installer.ps1 -Msi <path>` from an elevated interactive PowerShell. It tests the full MSI UI in both scopes, using a disposable standard Windows account and a verified non-elevated token for the user installation; checks Finish, shortcut targets/launch, associations and installed rendering; then uninstalls each test installation. It refuses to overwrite an existing installation and removes the temporary account, profile and staged test files afterward. Logs stay under `test-results/installer-windows/`. The system runner's `-Msi <path> -Install` option only performs a silent machine installation and is not the two-scope regression test. `./scripts/coverage-windows.ps1` includes native unit tests and an instrumented GUI session; its timings are separate from release performance measurements.

The shared control scenarios cover every 10% zoom step from 10% to 500% and back, endpoint clamping, manual zoom input/reset, TOC and file-panel hide/show, Tree/List, outline expansion/collapse and reading-position preservation during reflow. Fullscreen entry, interaction and exit follow the primary scenarios. Each action records its duration and reader dimensions. CI's timer mode checks controls and content without claiming frame performance or exercising desktop fullscreen transitions; run the default interactive mode for those checks.

Interactive regression ceilings are 250 ms for cold scrolling and 500 ms for a cold frame, zoom or pane reflow. Control timings include acknowledgement and two animation frames. Render-frame p95 remains a diagnostic distribution: the cold stress scenario repeatedly changes zoom while diagrams are being generated. Fullscreen transition durations are reported separately because they include the operating system's animation. These ceilings do not imply a constant frame rate or a globally optimal implementation.
