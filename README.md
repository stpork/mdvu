<div align="center">
  <a href="https://stpork.github.io/mdvu/"><img src="packaging/assets/AppIcon-256.png" alt="MDVu Markdown viewer" width="128" height="128"></a>
  <h1>MDVu — Markdown Viewer for Mac &amp; Windows</h1>

  <p><a href="https://stpork.github.io/mdvu/"><strong>stpork.github.io/mdvu</strong></a><br>
    <a href="https://stpork.github.io/mdvu/#download">Downloads</a> · <a href="https://stpork.github.io/mdvu/diagrams/">Diagram examples</a> · <a href="https://stpork.github.io/mdvu/#comparison">Comparison</a>
  </p>

  <p>
    Read Markdown, math and diagrams offline on macOS and Windows.<br>
    Open a single file or browse a folder. Export HTML from the same executable.
  </p>

  <p>
    <a href="https://github.com/stpork/mdvu/releases/latest"><img src="https://img.shields.io/github/v/release/stpork/mdvu" alt="Latest stable release"></a>
    <a href="https://github.com/stpork/mdvu/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://github.com/stpork/mdvu/actions/workflows/ci.yml/badge.svg?branch=main" alt="macOS, Windows and Linux build and tests"></a>
    <a href="#installation"><img src="https://img.shields.io/badge/macOS-13%2B-58677c?logo=apple" alt="macOS 13+"></a>
    <a href="#windows"><img src="https://img.shields.io/badge/Windows-10%20%2F%2011-58677c" alt="Windows 10 and 11"></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-58677c" alt="MIT license"></a>
  </p>
</div>

<p align="center">
  <img src="packaging/assets/MDVu.jpg" alt="MDVu showing a rendered Markdown document with navigation and reading controls" width="900" style="border-radius: 8px; box-shadow: 0 8px 30px rgba(0,0,0,0.12);">
</p>

[Install](#installation) · [Command line](#usage) · [Markdown dialects](#markdown-dialects) · [Diagrams](#offline-diagrams) · [Shortcuts](#keyboard-shortcuts) · [Build from source](#build-from-source)

MDVu uses AppKit and WebKit on macOS, Win32 and WebView2 on Windows, and a shared [Rust Markdown engine](src/core/) on both. Diagram and math engines ship with the app and load on demand. No account, telemetry, Java installation or separate diagram server is required.

**[Version 0.7.2](https://github.com/stpork/mdvu/releases/tag/v0.7.2)** keeps search highlights visible in code, separates light and dark diagram caches and preserves word boundaries in multiline headings. On Mac, file watching survives replacement saves. On Windows, Find uses the latest query and Enter opens the selected file. See the [changelog](CHANGELOG.md) for all changes.

## Installation

| Platform | Recommended download | Other options |
| --- | --- | --- |
| macOS 13 or later | [Signed universal DMG](https://github.com/stpork/mdvu/releases/latest/download/mdvu-macos.dmg) | Homebrew, universal ZIP or separate Apple Silicon and Intel ZIPs |
| Windows 10 or 11, x64 | [MSI installer](https://github.com/stpork/mdvu/releases/latest/download/mdvu-windows-x86_64.msi) | [Portable ZIP](https://github.com/stpork/mdvu/releases/latest/download/mdvu-windows-x86_64.zip) |

These links follow the latest stable build. For a reproducible installation, use a versioned asset and its SHA-256 file from [GitHub Releases](https://github.com/stpork/mdvu/releases). Releases from 0.5.0 onward include all six packages.

### macOS

Open the DMG and drag `mdvu.app` to Applications. To install the app and the `mdvu` command together, use Homebrew.

```sh
brew install --cask stpork/tap/mdvu
```

If you cannot write to `/Applications`, use `brew install --cask --appdir="$HOME/Applications" stpork/tap/mdvu`. Update with `brew upgrade --cask mdvu`.

With the manual installation, add a link to the executable if `~/.local/bin` is on your PATH. Keep the executable inside the app bundle with its libraries and resources.

```sh
mkdir -p "$HOME/.local/bin"
ln -s /Applications/mdvu.app/Contents/MacOS/mdvu "$HOME/.local/bin/mdvu"
```

For unattended CLI jobs use the Developer ID distribution. The Mac App Store build is sandboxed. In that build, choose **File → Open** and select a folder to grant read access to neighboring files and relative resources. Selecting a single document grants access to that file alone.

#### If macOS blocks MDVu

Starting with 0.7.0 the direct distribution uses Developer ID signing and Apple notarization. Homebrew installs the notarized universal app from the ZIP. Leave Gatekeeper enabled. Compare the downloaded file with the checksum for the same version and architecture. Replace a damaged or mismatched download. See [Apple's first-launch guidance](https://support.apple.com/en-us/102445).

### Windows

MDVu uses the installed Microsoft Edge WebView2 Runtime. The MSVC package includes the loader and C runtime. If the viewer cannot initialize WebView2, check that the runtime is installed.

- **MSI** installs a Start Menu shortcut, adds the command to PATH and registers Markdown and [diagram extensions](#offline-diagrams) in **Open with**. Choose **Install for current user only** for `%LOCALAPPDATA%\Programs\MDVu` or install for all users in `C:\Program Files\MDVu` with administrator rights.
- **ZIP** contains the portable `mdvu.exe`. Extract it and run `.\mdvu.exe README.md` from PowerShell. Use this option to try the reader without changing file associations.

For an unattended MSI installation use one command, with the actual name of the downloaded file.

```cmd
:: Current user
msiexec /i mdvu-0.7.2-windows-x86_64.msi ALLUSERS=2 MSIINSTALLPERUSER=1 /qn

:: All users, from an elevated prompt
msiexec /i mdvu-0.7.2-windows-x86_64.msi ALLUSERS=1 /qn
```

The build produces a [WinGet manifest](packaging/winget/com.st.mdvu.yaml.template) for `com.st.mdvu`, a Scoop manifest for the portable ZIP and a Chocolatey submission template. Registry publication is separate. When the release includes `mdvu.json`, Scoop can use `scoop install https://github.com/stpork/mdvu/releases/latest/download/mdvu.json`.

## Usage

```sh
mdvu README.md
mdvu --navigator ./docs
mdvu --theme dark --dialect obsidian note.md
mdvu architecture.puml
```

On macOS, pass several documents to open separate windows. On Windows, pass one path per invocation.

### Export and automation

```sh
mdvu README.md -o README.html
mdvu architecture.puml --standalone -o architecture.html
mdvu --toc README.md
mdvu README.md --stdout
printf '# Notes\n' | mdvu - -o notes.html
```

Use one output mode per invocation. `--standalone` embeds the diagram and math engines the document needs. A linked local image still needs to be available to the reader.

On macOS, `mdvu --snapshot view.png README.md` captures the rendered window. Use an unlocked desktop, an existing output directory and one supported file. Snapshot mode cannot be combined with HTML export, a table of contents or benchmarking.

### CLI options

| Flag | Description | Default |
| :--- | :--- | :--- |
| **`-o, --output <FILE>`** | Write rendered HTML to file instead of opening GUI | None |
| **`--stdout`** | Write HTML to standard output | Disabled |
| **`--toc`** | Print the table of contents as JSON | Disabled |
| **`-s, --standalone`** | Embed the required offline diagram & math engines | `false` |
| `--title <TITLE>` | Override document title | Automatic |
| `-t, --theme <system\|light\|dark>` | Color theme for document and diagrams | `system` |
| `-d, --dialect <PROFILE>` | Choose `generic`, `github`/`gfm`, `obsidian`, `mkdocs`, `docusaurus`, `commonmark`, `hugo` or `auto` | Automatic, falling back to `generic` |
| `--full-width` | Open in edge-to-edge full width mode | Saved on macOS, off on Windows |
| `--navigator` | Open with the File & Vault Navigator pane visible (`⌥⌘D`) | Saved on macOS, off on Windows |
| `--no-mermaid` | Show source for Mermaid, ZenUML, PlantUML and Graphviz diagrams. KaTeX stays enabled. | Diagram rendering enabled |
| `--snapshot <file.png>` | Capture one rendered document on an unlocked macOS desktop | None |
| `--benchmark <FILE>` | Measure Markdown processing without opening the GUI | Disabled |
| `--version` | Display version information and exit (`-v` on macOS, `-V` on Windows) | None |
| `-h, --help` | Display command-line usage help | None |

---

## Features

### Markdown dialects

MDVu supports CommonMark, GitHub tables and task lists, autolinks, strikethrough, footnotes and YAML front matter. Select a profile with `--dialect`, a `dialect: obsidian` front matter entry or an opening `<!-- dialect: obsidian -->` comment. On macOS you can also use **View → Dialect**.

| Content | Examples |
| --- | --- |
| Obsidian | `[[document]]`, `[[#section]]`, `[[document\|label]]`, `![[diagram.png]]` and foldable callouts such as `[!NOTE]-`. Audio, video and PDF embeds appear as links. |
| MkDocs | `!!! note "Title"`, `??? tip`, `???+ warning` |
| Docusaurus and VuePress | `:::note`, `:::tip[Title]`, `:::warning` and `:::danger` containers |
| CriticMarkup | `{++added++}`, `{--removed--}`, `{~~old~>new~~}`, `{==highlight==}`, `{>>comment<<}` |
| Inline formatting | `H~2~O`, `mc^2^` and `^^underlined^^` |
| Table of contents | `[[_TOC_]]` or `[TOC]` on its own line |
| Math | Inline `$...$`, display `$$...$$` and fenced `math` blocks use bundled KaTeX and MathML. |

Fenced code stays literal. Presentation HTML and styles can be retained. The document policy limits script execution to bundled scripts and blocks event handlers in the Markdown source.

### Offline diagrams

Open these files from Finder or Explorer, the app's Open dialog, the file navigator or the command line. Drag and drop works on both platforms. Markdown documents can use the same engines through fenced code blocks.

| Engine | Standalone files | Markdown fence |
| :--- | :--- | :--- |
| Mermaid | `.mmd`, `.mermaid` | `mermaid` |
| ZenUML | `.zenuml` | `zenuml` or `mermaid` with a `zenuml` directive |
| PlantUML | `.puml`, `.plantuml`, `.pu`, `.iuml`, `.wsd` | `plantuml`, `puml` |
| Graphviz DOT | `.dot`, `.gv` | `dot`, `graphviz`, or `@startdot` inside a PlantUML fence |

Browse the [verified diagram gallery](https://stpork.github.io/mdvu/diagrams/) for the source and rendered SVG of each example. PlantUML include fragments need a complete diagram to render.

#### Renderer details

- **Mermaid 13.0.0** includes ZenUML and ELK layouts. Set `config.layout` to `elk` in the diagram front matter. For a JSON diagram, put `json` on the first line of a Mermaid fence and the JSON document below it. A plain JSON fence remains source code.
- **PlantUML Core 1.2026.10** uses the bundled JavaScript and WebAssembly runtime. C4-PlantUML 2.14.0, ArchiMate 3.2.2, built-in themes, Chen ER, Salt and Creole work offline. For example, use `!include <C4/C4_Context>` in a complete diagram. The JavaScript port lacks Ditaa, standalone AsciiMath/LaTeX, chronology, files, board, wire, flow, HCL, BPM, git and Sudoku.
- **Graphviz 16.1.3** runs through Viz.js 3.32.0. DOT and PlantUML share that runtime.

The viewer loads compressed engines on demand and mounts diagrams near the viewport. A separate renderer handles the work. SVG cache entries depend on the input, renderer, runtime manifest, theme and output format. The default cache lives in `~/Library/Caches/mdvu/diagrams` on macOS or `%LOCALAPPDATA%\mdvu\Caches\diagrams` on Windows. Set `MDVU_CACHE_DIR` to isolate a test.

### Reading and navigation

The left sidebar shows the current document's headings. The right sidebar shows a file tree or recursive list. Open a folder explicitly to keep that folder as the root. When opening a single note, MDVu looks for a parent `.git` or `.obsidian` directory. Switch views without reloading the document.

- **macOS** loads tree branches on demand and lists up to 5,000 files. An opened folder selects the first Markdown file in the sorted recursive list. Click the title to open a document or folder. Double-click to zoom the window. A two-finger swipe moves through history. Above 105% zoom, overflowing content takes priority for panning.
- **Windows** scans up to six levels deep and also accepts text files. It prefers a top-level README or index, then the first top-level Markdown file. Press Enter to open the highlighted file or double-click a folder to toggle it.

Both platforms skip ignored directories, app packages and directory symlinks. When no Markdown file is available, the navigator can open a supported diagram. The reading column is normally limited to 920 px. Switch to full width for wide tables, code or diagrams. Zoom buttons change the scale by 10%. Type a value from 10% to 500% or reset to 100%.

## Keyboard Shortcuts

| Action | macOS | Windows |
| :--- | :--- | :--- |
| Open File | `⌘O` | `Ctrl+O` |
| Open Folder / Vault | `⌘O` (select a folder) | `Ctrl+Shift+O` |
| Close Window | `⌘W` | `Ctrl+W` / `Alt+F4` |
| Reload Document | `⌘R` | `F5` / `Ctrl+R` |
| Zoom In (+10%) | `⌘+` / `⌘=` | `Ctrl++` / `Ctrl+=` |
| Zoom Out (-10%) | `⌘-` | `Ctrl+-` |
| Actual Size (100%) | `⌘0` | `Ctrl+0` |
| Toggle Fullscreen | `^⌘F` | `F11` |
| Toggle Table of Contents | `^⌘S` | `Ctrl+B` |
| Toggle File / Vault Navigator | `⌥⌘D` | `Ctrl+Shift+D` |
| Find in Document | `⌘F` | `Ctrl+F` |
| Find Next / Previous | `⌘G` / `⇧⌘G` | `F3` / `⇧F3` |
| Toggle Full Width Mode | `⇧⌘W` | `Ctrl+Shift+W` |
| Navigate Back / Forward | `⌘[` / `⌘]` | `Alt+←` / `Alt+→` |
| Quit Application | `⌘Q` | `Alt+F4` |

---

## Build from source

Clone [the repository](https://github.com/stpork/mdvu) on `develop` for current work, or check out a release tag such as `v0.7.2` for a specific version. Use stable Rust with Cargo. Python 3.11+ and Node.js run the shared tests.

```sh
git clone --branch develop https://github.com/stpork/mdvu.git
cd mdvu
cargo test --locked -p mdvu-core
python3 -m unittest discover -s tests -p 'test_*.py'
```

**macOS** requires Swift 6 and Apple developer tools. Build with `make app` or `./build.sh app`. Run `dist/mdvu.app/Contents/MacOS/mdvu --version` to check the bundle. A universal build with `./build.sh universal` needs the `aarch64-apple-darwin` and `x86_64-apple-darwin` Rust targets.

**Windows** requires MSVC C++ build tools, the Windows SDK and WebView2. In PowerShell, use `.\build.ps1 app` for the application or `.\scripts\build-windows.ps1` for the ZIP, MSI and package manifests. The packaging script verifies its WiX 7.0.1 download. Cross-compiling with `./build.sh windows` produces only the portable ZIP.

The [contributor guide](AGENTS.md) covers platform checks. The [architecture guide](ARCHITECTURE.md) explains the Rust bridge, offline renderers and release process. CI produces test packages. Signing and notarization take place on the release Mac.

## License and credits

* **Author**: Finn de Bear ([finndebear@gmail.com](mailto:finndebear@gmail.com))
* **License**: Released under the [MIT License](LICENSE).

### Third-party software and licenses
* [pulldown-cmark](https://github.com/raphlinus/pulldown-cmark) — MIT / Apache-2.0 (c) Raph Levien and pulldown-cmark contributors.
* [wry](https://github.com/tauri-apps/wry) & [tao](https://github.com/tauri-apps/tao) — MIT / Apache-2.0 (c) The Tauri Programme within The Commons Conservancy.
* [brotli-decompressor](https://github.com/dropbox/rust-brotli-decompressor) and its allocators — BSD-3-Clause, © Dropbox, Inc.
* [Mermaid.js 13.0.0](https://github.com/mermaid-js/mermaid) — MIT (c) Knut Sveidqvist and Mermaid Contributors.
* [Mermaid ZenUML and ELK layout modules 13.0.0](https://github.com/mermaid-js/mermaid/tree/develop/packages) — MIT (c) Mermaid Contributors.
* [elkjs 0.12.2](https://github.com/kieler/elkjs) — EPL-2.0 or GPL-3.0-or-later.
* [PlantUML Core 1.2026.10](https://github.com/plantuml/plantuml) — MIT (c) PlantUML Team.
* [Viz.js 3.32.0 (Graphviz 16.1.3)](https://github.com/mdaines/viz.js) — MIT (c) Michael Daines, Graphviz Contributors.
* [KaTeX 0.19.2](https://github.com/KaTeX/KaTeX) — MIT (c) Emily Eisenberg, Sophie Alpert, and KaTeX Contributors.
