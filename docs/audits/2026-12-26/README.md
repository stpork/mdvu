# MDVu audit · December 26, 2026

> **Historical baseline.** The observations below predate the fixes. See the [resolution record for all 83 items](RESOLUTION.md) for subsequent work, the [changelog](../../../CHANGELOG.md) for shipped versions and the [current reader guide](../../../README.md) for today's behavior.

The application baseline was `develop` at `eb515e1` (0.6.1), with local dependency updates. The separate website checkout was at `382bb6e`. Source locations refer to those revisions. Paths are relative to the application root unless marked as website paths.

The review covered the shared Rust engine, C ABI, Swift/AppKit/WebKit, Windows/WebView2, browser code, export and packaging. The website review covered page generation, gallery data, scripts and Pages. The 0.6.1 release remained unchanged.

**Decision at the time.** Address silent text loss and rewritten destinations in B01–B04 first. Align links and headings, then check reloads and window recovery. Native Windows verification with WebView2 and WiX was still required.

| Evidence | Contents |
| --- | --- |
| [CLI reproducer](reproduce.py) and [observations](observations.json) | Captured behavior of individual inputs |
| [Dependency inventory](dependencies.csv) | Locked versions and build tools on the audit date |
| [Brave measurements](diagrams.csv) and [inspection script](inspect-diagrams.js) | Geometry checks for 80 examples |

The 83 items comprise 29 correctness findings, 12 resource proposals, 12 simplifications, 12 performance hypotheses and 18 product or verification proposals. The first ten rows of each group reflect the original priorities. F01–F05 describe work performed during the review. The [original report](https://github.com/stpork/mdvu/blob/b0c43afb703e95323c94110264cd6ac4777f3fb1/docs/audits/2026-12-26/README.md) retains the full wording at that revision.

## Correctness and risk

Of the 29 findings, 24 had an observable example or function-level reproduction. B22–B26 came from code inspection and needed runtime confirmation. P1 covers changes to document content, destinations or file choice. P2 covers local display, navigation and interaction errors. P3 covers rare cases and diagnostics. In examples `\n` means a line break. Rendering did not modify the source Markdown on disk.

| ID | Evidence and location | Observation and verification |
| --- | --- | --- |
| B01 · P1 | CLI · `src/core/src/parser.rs:429–548` | A late callout marker in `> first paragraph\n>\n> [!NOTE] header\n> second` removed the first paragraph. A literal `**MDVU-CALLOUT-TIP**` could do the same. Recognize markers at block boundaries and test paragraphs on both sides of the 200-byte lookback. |
| B02 · P1 | CLI + Brave · `src/core/src/pipeline.rs:355–366,848–958` | After `[TOC]` or `$$x^2$$`, a following `# Next` and `**bold**` stayed literal until a blank line. The heading disappeared from both the DOM and `--toc`. Close the inserted HTML block and test LF, CRLF, lists and quotes. |
| B03 · P1 | CLI · `pipeline.rs:181–257,661–694`, `parser.rs:141–177,380` | A reference to `https://example.org/~me~/index` acquired escaped subscript markup. A bare URL ended at the host. Protect destinations and definitions. Compare the exact URLs and keep `H~2~O` working. |
| B04 · P1 | CLI · `pipeline.rs:369–508` | The admonition pass rewrote `!!! note` and indented text inside `<pre>`. Skip raw HTML and code ranges. Compare text, spacing and markup. |
| B21 · P1 | Rust · `src/core/src/navigator.rs:155–185,250–278`, `src/windows/src/main.rs:1564–1566` | With `.draft.md` and `public.md`, the shared Windows selection logic opened the hidden file while the tree listed only the public one. Use the same filter and cover hidden READMEs and symlinks. |
| B05 · P2 | CLI + Brave · `pipeline.rs:563–598`, `assets/app.js:396–400` | `[[Other#My Header]]` produced `Other.md#My%20Header` while the local link used `#my-header`. Resolve exact IDs before normalized slugs and test navigation back across files. |
| B06 · P2 | CLI · `pipeline.rs:258–259,518–533`, `parser.rs:514–536` | Inline code in a callout title consumed the next body line. Parse the entire heading line, including nested elements. |
| B07 · P2 | CLI · `parser.rs:532–548` | Two callout markers in one quote exposed `MDVU-CALLOUT-TIP`. Preserve the second marker as text or parse a separate block. Test nested quotes. |
| B08 · P2 | CLI + Brave · `pipeline.rs:205–224,835–848` | In `$a<b>c$`, the comparison became an HTML tag and never reached KaTeX. Bound math before splitting HTML and test adjacent real tags. |
| B28 · P2 | CLI + Brave · `tests/fixtures/test-complete.md:5583`, `pipeline.rs:848–907` | Prices `$5` and `$10` consumed a later `$x=2$` expression in OPT-MATH-006. Do not skip unescaped delimiters. Expect two literal prices and one valid expression. |
| B09 · P2 | CLI · `pipeline.rs:585–592` | `[[Other.markdown]]` and `[[Other.mdown]]` gained a second extension. Use the shared extension set and test mixed case and extensionless names. |
| B10 · P2 | CLI · `pipeline.rs:533–557` | PDF fragments and audio aliases became images. A width parameter leaked into the URL as `%7C200`. Split the path, fragment and options before deciding the element type. |
| B11 · P2 | CLI · `pipeline.rs:510–605,614–683` | Escaping wiki links and CriticMarkup left generated markup in the output. Test one and two backslashes before the opener. |
| B12 · P2 | CLI · `pipeline.rs:117–169,334–352` | A YAML header starting with `# help` selected Obsidian but exposed metadata as headings. Share the front matter parser between detection and display. |
| B13 · P2 | CLI + Brave · `parser.rs:82–94,179–215`, `assets/app.js:35–45` | CLI and browser generated different IDs for `İSTANBUL`, Greek final sigma and `A[^n]`. Share Unicode, footnote and duplicate-heading cases. |
| B14 · P2 | CLI + Brave · `parser.rs:179–235`, `assets/app.js:35–45` | Raw HTML and Markdown headings with identical text produced two browser IDs and one misleading CLI entry. Include both in a single ordering and duplicate counter. |
| B15 · P2 | CLI + Brave · `assets/app.js:397,412`, `src/windows/src/gui_shell.rs:974–981` | `#percent%2520id` was decoded twice before matching `percent%20id`. Decode once. Test literal percent signs, spaces, non-Latin text, history and the browser fallback. |
| B16 · P2 | CLI · `pipeline.rs:970–985`, `gui_shell.rs:969–978` | A literal `100%20Done` was treated as an escape and `Why?` as a query. Encode filenames separately from fragments. Check percent on both hosts and question marks on Mac. |
| B17 · P2 | CLI · `pipeline.rs:265–267,355–366` | `<span>before</span>[TOC]<span>after</span>` produced nested paragraphs. Require true line boundaries on both sides. |
| B18 · P3 | CLI · `parser.rs:285–298` | An anchor closed with `</a >` suppressed the next email autolink. Ignore whitespace around the closing tag name. Verify email inside and outside the link. |
| B19 · P2 | CLI macOS · `src/macos/CLIOptions.swift:132–197`, `src/macos/main.swift:44–76` | `--toc first.md second.md` silently used one file. Combining `--benchmark` and `--toc` returned timings instead of JSON. Reject incompatible export modes and preserve multi-window GUI use. |
| B20 · P3 | Mac CLI and Windows source · `src/macos/main.swift:53–68`, `src/windows/src/main.rs:248–258` | Invalid byte FF on stdin became U+FFFD on macOS while file input was strict. Exercise the same invalid sequence as a file and on stdin on both hosts. |
| B22 · P2 | Windows source · `main.rs:1358–1397,1570–1576` | A 150 ms debounce carried no path or generation. Saving A and selecting B could reload B, especially with matching basenames. Capture the full path and generation and assert zero stale reloads. |
| B23 · P2 | macOS source · `src/macos/UI/DocumentWindowController.swift:1252,1379–1381` | Losing WebContent after first load could leave no recovery path when `pendingFullLoad` was empty. Restore the current generation and scroll position once. Surface repeated failure. |
| B24 · P2 | macOS source · `src/macos/Diagrams/DiagramRenderingService.swift:109–127` | A diagram process dying between jobs could leave its WebView alive. Simulate termination while idle and verify the next render uses a fresh view. |
| B25 · P3 | macOS source · `src/macos/UI/VaultNavigator.swift:118–144` | The vault scan stopped at 5,000 Markdown files before sorting. Compare equivalent trees created in opposite orders. Sort before limiting or paginate. |
| B26 · P3 | Rust source · `navigator.rs:562–580` | A partial SVG write left a temporary file. Clean up after both write and rename errors, then confirm repeated failures do not grow the directory. |
| B27 · P3 | Node helper · `assets/diagram-output.js:15–20` | A synthetic Mermaid failure said `PlantUML rendering failed`. Report the actual engine and exercise both branches of the helper. |
| B29 · P3 | Test code · `tests/ui/check-fixture.js:213` | The fixture matcher accepted [A, A] in place of [A, B]. Compare normalized error multisets and required messages. Include a negative test with B missing. |

The following proposals are historical experiments. Compare the same input, viewport, engines and cache state. Keep output equivalence separate from changes in resource use.

## Size, memory and disk proposals

| ID | Location | Observation and verification |
| --- | --- | --- |
| O01 | `src/core/src/navigator.rs:443–580` | The memory cache capped 128 entries at 16 MiB, while disk limits applied per file. Prune by volume and age. Measure 10,000 edits across engine versions and retain recent SVGs. |
| O02 | `src/core/src/template.rs:27–75` | Avoid copying a multi-megabyte `extra_scripts` string. Reserve the final output buffer and write directly. Compare peak export memory and HTML structure. |
| O03 | `src/core/src/ffi.rs:201–246`, `src/macos/RustBridge/MdvuCoreBridge.swift:246–289` | The ABI kept body and TOC JSON alive for HTML-only export. Request only needed fields through a compatible new entry point. Check RSS and ensure the unused TOC is never serialized. |
| O04 | `src/core/src/assets.rs:103–122` | Avoid retaining raw Mermaid, escaped Mermaid and intermediate JSON at once. Escape into the destination and compare first and repeated exports without changing lazy native loading. |
| O05 | `assets/app.js:473–530` | Common Find terms mounted every matching SVG and created many marks. Keep ranges and highlight a window around the active match. Check exact counts, DOM size and memory for a single letter. |
| O06 | `src/core/src/navigator.rs:535–559` | Copying a whole SVG under the cache lock extends lock time. Share immutable strings with `Arc<str>` and copy out after unlocking. Measure repeated diagrams. |
| O07 | `src/core/src/parser.rs:255,297–369` | Stream ordinary code through the HTML writer and buffer only special languages. Test a large block followed by 1,000 short ones to detect retained capacity. |
| O08 | `src/windows/src/main.rs:410–423`, `assets/diagram-renderer.js:18` | Two queued items plus one active item still allow large payloads. Align JS and Rust limits in bytes. Check multilingual SVG near the limit and keep the reader responsive. |
| O09 | `src/core/src/navigator.rs:519–532` | Check byte length before allocating a lowercase SVG copy. Preserve validation and compare an ordinary cache hit with a 10 MB or larger input. |
| O10 | `src/macos/UI/VaultNavigator.swift:118–144,367–374` | Replace two 5,000-entry arrays with bounded selection and explicit priorities. Try 5,000 diagrams before 5,000 notes and check B25 ordering. |
| O11 | `assets/app.js:127–129` | Keep full timing history for profiling and bounded aggregates for normal reading. Measure a long sequence of file switches. |
| O12 | `src/core/src/pipeline.rs:848–868` | Compare lists of candidate closing delimiters with compact offsets or byte cursors. Require fewer allocations and linear behavior on unclosed math. |

## Simplification proposals

| ID | Location | Observation and verification |
| --- | --- | --- |
| S01 | `src/core/src/pipeline.rs:518–532`, `parser.rs:429–550` | Replace the HTML round trip and synthetic markers with structured callout events. Test B01, B06, B07 and nested quotes first. |
| S02 | `src/core/src/lib.rs:33–125`, `ffi.rs:127–246` | Group positional flags in Rust `RenderOptions`. Keep existing ABI wrappers and test an older client. |
| S03 | `src/windows/src/gui_shell.rs:4–1250`, `tests/ui/windows-find.test.cjs:6–9` | Extract Windows HTML, CSS and JavaScript from the Rust string. Send initial state as JSON and test imported functions instead of source delimiters. |
| S04 | See linked evidence | Separate navigation generations and zoom from the 2,313-line window controller. Complete B before A and cancel a pending load. |
| S05 | See linked evidence | Split export, file watching and result application out of the 2,321-line Windows entry point. Remove unused parameters from `update_webview_document` and build each step with MSVC. |
| S06 | `src/core/src/navigator.rs:24–56`, `src/macos/CLIOptions.swift:37–63` | Use one list for diagram languages, file associations and dialogs across hosts. Check BOM handling and fences containing tildes. |
| S07 | `assets/app.js:196–204`, `assets/diagram-renderer.js:10–13` | Share Mermaid initialization between native and export paths. Compare background, limits, ELK and light → dark → light. |
| S08 | `src/core/src/template.rs:45–75`, `src/macos/Rendering/HTMLDocument.swift:4–25` | Share the HTML skeleton and compare normalized DOM. Preserve differences in base URL, nonce and native handlers. |
| S09 | `src/core/src/navigator.rs:282–334`, `DocumentWindowController.swift:71` | Cover fractional zoom, typed percentages, bounds and steps with shared examples before consolidating the rules. |
| S10 | `assets/app.js:565–566` | Give cancellation, observer cleanup and reinitialization named lifecycle functions. After ten document swaps each handler should run once. |
| S11 | `src/core/src/pipeline.rs:369–508` | Replace admonition flags with explicit states and one finish operation at line boundaries and EOF. Test mixed fences and indentation. |
| S12 | `scripts/test-macos-system.py:93–100`, `tests/ui/check-content.js:40–51` | Share fixture IDs and expected results across Python, JavaScript and both native hosts. Detect missing, duplicate and unexpected IDs. |

Change one variable per experiment. Keep reference HTML and report p50 and p95 on the same machine. Parser time and window startup measure different intervals.

## Performance hypotheses

| ID | Location | Observation and verification |
| --- | --- | --- |
| P01 | `src/windows/src/main.rs:1142–1160` | The Windows worker scanned six directory levels before sending DocumentReady. Deliver the document first and send a generation-bound tree later. Time the first readable frame on 10,000 files and a network folder. |
| P02 | `src/core/src/pipeline.rs:181–257,322–331,361,518,670,840` | TOC, wiki, math and extensions caused repeated Markdown passes. Count parser calls, combine compatible transforms and preserve offsets. Compare mixed and heavy medians and rerun B01–B18. |
| P03 | `src/windows/src/main.rs:538–558,878–888`, `gui_shell.rs:919–925` | Switching files rebuilt an unchanged Windows tree. Send a revision and selected path. Measure IPC bytes and latency over 100 switches, including a root change. |
| P04 | `src/macos/UI/VaultNavigator.swift:61,147–177,434–451,478–505` | On Mac, opening tree nodes still read directories synchronously. Load children asynchronously with cancellation. Measure the longest main-thread pause on a remote folder. |
| P05 | `assets/app.js:242–258` | Diagram scheduling repeatedly queried layout for shared containers. Reuse IntersectionObserver results and two priority queues. Count geometry reads and time the first visible diagram after a jump to the end. |
| P06 | `assets/app.js:461–530` | Find rebuilt text groups for every keystroke. Reuse a generation-bound index of unchanged blocks and measure time to match count while preserving search across inline markup. |
| P07 | `src/core/src/pipeline.rs:369–508` | A literal `!!!` in prose caused all lines to be serialized. Allocate only after the first actual admonition and compare plain prose with a document containing real blocks. |
| P08 | `src/macos/CLIOptions.swift:54–60`, `src/core/src/navigator.rs:39–48` | Replace split strings and grapheme iteration with a UTF-8 scan for the longest run of tildes. Compare large standalone inputs and embedded fence characters. |
| P09 | `assets/app.js:35–45` | Use textContent for simple headings instead of cloning nodes. Measure 10,000 headings and check IDs with images and footnotes. |
| P10 | `src/windows/src/main.rs:1142–1160` | A superseded read and scan continued after selection changed. Recheck ownership between read, parse and scan. Switch Heavy → Light → Light and validate the last document and history. |
| P11 | `assets/app.js:457–460` | Compare repeated Unicode class searches with a lazy map for short queries and long pasted text. Account for first-use cost and memory. |
| P12 | `src/core/src/navigator.rs:227–247` | Confirm the tree flattening sort is on a hot path before caching lowercase keys. Count conversions and compare mixed-case ordering. |

## Product and verification proposals

| ID | Location | Observation and verification |
| --- | --- | --- |
| U03 | `tests/ui/check-content.js:25–51` | SVG existence missed clipping in D051 and D091. After mounting, check label bounds within 1 CSS px. Check expected words in D028, D032, D051, D077, D079 and D091. Keep screenshots for complex shapes. |
| U04 | `tests/ui/check-content.js:50–56` | Require valid formulas and required images to pass. List intentional KaTeX failures separately and test a missing image. |
| U05 | `scripts/test-macos-system.py:74–100` | A resumed audit could reuse obsolete expectations and results outside the new filter. Fingerprint the final script per document and the selected list. Change one expectation and verify selective rerun. |
| U06 | `src/core/src/template.rs:27–46` | Standalone exports could silently omit an unavailable engine. Test removal of a required resource from a copy of the app. Plain text must remain exportable. |
| U07 | `scripts/release-assets.py:87–94` | Validate uploaded GitHub digests and complete inventory against the local manifest. An equal-length mismatch must keep the release in draft. |
| U08 | `.github/workflows/ci.yml:37,48,154,171` | Record rustc, Swift, SDK, WebView2, WiX and package versions. Pin release tooling and separately exercise the current stable channel. |
| U09 | `scripts/update-renderer-assets.py:11–20` | Validate Node and npm before updating renderers. Rebuild from clean dependencies and explain each manifest and compressed-file change. |
| U10 | `src/windows/src/main.rs:612–626` | Windows ignored watch and unwatch errors. Show a discreet indicator, test directory replacement and retain manual reload. |
| U11 | `src/windows/src/main.rs:579–589` | A failed WebView update could advance history. Require acknowledgment for the selected generation, record failure without document contents and retry only the active file. |
| U12 | `src/macos/Diagrams/DiagramRenderingService.swift:27–33`, `src/windows/src/diagram_worker.rs:38–47` | Distinguish invalid requests, busy workers and oversized diagrams. Preserve the source and retry only when busy. Check diagnostics around one million bytes. |
| U01 | `src/core/src/pipeline.rs:139–169` | A YAML tag sequence hid the entire header, including scalar dialect. Document the subset or preserve unknown fields while extracting scalars. Test comments and multiline values. |
| U02 | `pipeline.rs:614–686` | CriticMarkup containing a link retained literal markers. Define nesting rules and preserve both link text and destination. |
| U13 | Website · `scripts/build.py:265–284` | The gallery estimated card heights at 340 px. Measure row imbalance and horizontal scrolling in both languages at 360, 390, 768, 1024, 1280, 1440 and 1920 px, at breakpoints and with enlarged text. |
| U14 | Website · `scripts/check.py:56–68,219–224` | Add label geometry checks to structural and hash checks. Test the direct SVG, preview and modal in both themes. Save browser version and bounds and check keyboard access. |
| U15 | Website · `mdvu/assets/site.js:49–64` | The clipboard fallback assumed a code element and Selection. Test every button with clipboard access allowed and denied. Compare the entire Markdown including fences and report missing targets accessibly. |
| U16 | `packaging/homebrew/mdvu.rb.template:2` | Replace the example cask version 0.4.0 with a placeholder. Check the generated cask against version.txt and the ZIP before drawing conclusions about the deployed tap. |
| U17 | `scripts/build-windows.ps1:139` | The old `stpork.mdvu` template specified manifest schema 1.6.0. Validate generated WinGet metadata and package URL on Windows. Check client compatibility before changing the schema. |
| U18 | `scripts/test-cli.py:98–159` | Four Windows-only export, permission and lock tests were outside cross-compilation. Run both MSI scopes, WebView2 launch, export, A → B → A, lock, uninstall and reinstall against the exact release commit. |

## Changes made during the audit

| ID | Change and evidence |
| --- | --- |
| F01 | Mermaid 12.4.1 and the external ZenUML extension gave two overlapping label pairs each in D005 and D013. Mermaid 13.0.0 bundled ZenUML, with ELK 13.0.0 loaders registered by the asset builder. Both examples passed after removing old registrations in worker and export paths. |
| F02 | D051's host label exceeded the top by 8 CSS px. D091 extended 3.9 px left. D053 and D057 exceeded bounds by 1.1–1.2 px on narrow screens, without conclusive glyph loss. `assets/plantuml-adapter.mjs:1–27` accounted for negative coordinates and added two units for strokes and font overhang in regex, packetdiag, Salt and Gantt. The fix applied to cached and exported SVGs without reading DOM geometry. |
| F03 | White regex labels had a light `#E8E8FF` background. Only the default paired fill and stroke changed in dark mode. D051 labels became visible without changing light colors or other formats. |
| F04 | A five-million-byte minimum rejected smaller Mermaid builds. Tests switched to decompression, integrity, module versions, ZenUML and ELK loading. D116 added nested JSON. D092, D093 and D116 passed in native WebKit. |
| F05 | Stale Clippy and LLVM Tools components were restored in the stable toolchain. Versions, builds and installed targets were checked again. |

D051 was the PlantUML regex diagram with scheme, host and path. D079 was the ABNF email example. The website used its own published SVGs and required separate checks.

## Dependencies on December 26

The [inventory](dependencies.csv) compared locked dependencies with stable, non-yanked Cargo versions, npm's latest tag, GitHub releases and installed tools. `current` meant a match on the audit date. `constrained` meant an older version remained somewhere in the graph. The direct and transitive windows-sys entries were recorded separately. For a new build, use the actual manifests and lockfiles.

| Component | Recorded state |
| --- | --- |
| Rust | 19 direct third-party dependencies including platform and development sections. All 19 were current. 24 lock entries changed, including notify 9.0.0 → 9.0.1, tokio 1.54.2 → 1.55.0 and cc 1.14.0 → 1.16.0. |
| Cargo.lock | 315 external package/version pairs across 307 names. No yanked or missing entries. A further dry run suggested zero changes. |
| Constraints | 44 names had earlier transitive versions. Examples included windows 0.62.2 through tao and webview2-com versus 0.101.0, and target-lexicon 0.13.5 pinned by cfg-expr 0.20.11 versus 0.13.6. Cross-platform dependencies were included. |
| npm | 7 direct and 64 transitive entries, down from 176. The external ZenUML package and unused overrides were removed. The elkjs override selected 0.12.2 over layout-elk's 0.12.0. |
| Engines | Mermaid and layout-elk 13.0.0, elkjs 0.12.2, KaTeX 0.19.2, esbuild 0.28.2, PlantUML Core 1.2026.10 and Viz.js 3.32.0. C4 2.14.0 and ArchiMate 3.2.2 were checksum-verified on rebuild. |
| Dependency reports | At the time, the npm and OSV reports recorded zero matches before and after the updates. Coverage excluded the OS, drivers and system WebKit and WebView2. |
| Rust tools | Rust and Cargo 1.99.1 → 1.101.0, rustup 1.29.1 → 1.29.4 and cargo-llvm-cov 0.9.1 → 0.9.4. Clippy 0.1.101, LLVM Tools, rustfmt and nine installed targets were checked. |
| Build environment | Node.js 26.15.1, Python 3.14.11 and local npm 12.2.3. Homebrew supplied npm 11.21.3. Apple Swift 6.4.4, no external Swift packages and a macOS 13 deployment target. |
| CI and packages | WiX 7.0.1, checkout v7.0.1, upload-artifact v7.0.2, download-artifact v8.0.2, rust-cache v2.9.3 and stable Rust. The website moved upload-pages-artifact from v5.0.0 to v5.0.1 and already used deploy-pages v5.0.1. |

A separate clean build reproduced all three Brotli files and the manifest byte for byte. The following commands document the historical environment. Rebuild assets only in a disposable checkout.

```sh
npx --yes --package=npm@12.2.3 -c 'python3 scripts/update-renderer-assets.py'
npx --yes --package=npm@12.2.3 -c 'npm audit --prefix scripts/runtime-assets'
cargo update --dry-run --verbose
cargo tree --locked --target all --invert target-lexicon
cargo tree --locked --target x86_64-pc-windows-msvc --invert windows@0.62.2
python3 scripts/update-unicode-case-folding.py --check
```

## Package sizes

The baseline came from `git archive eb515e1`. Both sides used the same compiler and profile. Values count regular file bytes without symlinks. Mac apps were signed ad hoc. Windows used the GNU x64 build, not the MSVC installer.

| Artifact | 0.6.1 | Audit build | Change |
| --- | ---: | ---: | ---: |
| Mermaid before compression | 7 391 528 | 4 172 484 | −43.55% |
| mermaid.br | 1 458 252 | 1 094 914 | −24.92% |
| plantuml.br | 1 240 047 | 1 239 942 | −105 bytes |
| katex.br | 63 034 | 63 061 | +27 bytes |
| All three .br files | 2 761 333 | 2 397 917 | −13.16% |
| Standalone HTML, same catalogue | 12 905 334 | 9 541 318 | −26.07% |
| macOS arm64, embedded assets | 4 866 630 | 4 488 919 | −7.76% |
| macOS Universal, separate assets | 7 115 477 | 6 751 923 | −5.11% |
| Universal ZIP, ditto release flags | 4 728 935 | 4 379 930 | −7.38% |
| Windows x64 GNU release EXE | 5 895 168 | 5 531 136 | −6.18% |

Both HTML exports used the original `test-diagrams.md` and an empty cache. With the updated version labels the audit build produced 9,541,305 bytes.

## Timing and variability

Brave 159.1.101.68 on arm64 macOS 27.3.1 opened the two local exports in alternating order. In six pairs the median interval from `__mdvuRenderDiagrams({all:true})` after engine readiness to promise resolution changed from **2,484 to 1,884.75 ms (−24.12%)**. Each run rendered 80 figures in a dark 1350 × 900 viewport. The browser recorded no outgoing HTTP requests or page errors. Page preparation, work already underway and later inspection were outside the timed interval. These results do not measure native launch.

| Pair | A, ms | B, ms |
|---:|---:|---:|
| 1 | 3583.0 | 2607.0 |
| 2 | 3042.6 | 2209.9 |
| 3 | 2495.0 | 1883.6 |
| 4 | 2473.0 | 1885.9 |
| 5 | 2399.8 | 1880.3 |
| 6 | 2373.4 | 1853.1 |

The CLI benchmark measures the warm Markdown pipeline. It excludes file reads and actual diagram rendering. The first series used eight alternating pairs and seven iterations per launch. Parentheses show the range of run medians in milliseconds.

| Document | Bytes | 0.6.1 | Audit build |
|---|---:|---:|---:|
| test-light | 109 717 | 1.525 (1.36–3.17) | 1.355 (1.29–3.10) |
| test-complete | 228 171 | 8.26 (6.48–11.99) | 7.42 (6.46–8.41) |
| test-heavy | 1 653 057 | 15.395 (14.40–18.08) | 17.115 (14.62–22.10) |
| 100 copies of test-light | 10 971 700 | 193.965 (153.02–231.73) | 188.26 (127.76–242.40) |
| test-heavy. isolated repeat | 1 653 057 | 12.475 (12.16–12.84) | 12.435 (12.09–12.64) |

The initial Heavy slowdown did not recur in 24 pairs of 13 iterations. During concurrent UI tests a long file changed from 176.66 to 224.745 ms. Without that load it changed from 124.53 to 122.285 ms. Variability exceeded the differences between versions. The observations do not support a general parser speed claim.

## Verification and limits

| Area | Evidence on the audit date |
| --- | --- |
| Rust | 28 unit and 25 integration tests. Formatting and Clippy with warnings denied passed. |
| macOS | 103 tests in six suites. Verified ad-hoc signatures, arm64 and Universal packaging, both architectures in the app and Rust library, and ZIP integrity. Execution was on Apple Silicon only. |
| CLI | Both Mac variants passed 19 of 23 checks. Four were Windows-only. All 27 observations matched across the baseline and audit builds after excluding timings. |
| WebKit | Timer mode covered 41/41 documents and 652 checks. All 80 catalogue, three dependency-upgrade and two PlantUML standard library examples rendered on arm64 and Universal builds. Heavy and catalogue tests checked mounting, initial TOC width and offscreen release. Physical frames, screen lock and full-screen transitions were outside the timer run. |
| JavaScript and Python | 17 Node tests including Windows Find, History and Links, plus 20 Python tests. Python also invoked Node, so these counts overlap. Unicode 18.0.0 checks passed. |
| Windows | MSVC-target Clippy compiled test code. A GNU release executable was built. No Windows execution, WebView2, MSI, install-scope, upgrade or uninstall checks ran in this audit. |
| Website | Local `scripts/check.py`, ten release tests and the theme check passed. Only the Pages step changed. The live site was not republished. |
| CI | The historical workflow moved from forced Xcode 16 on macos-15 to Xcode 27.2 on xcode-27. Runner image 20261216.0451.1 listed 27.3 as a release candidate. Both hosts gained dependency-upgrade checks. YAML and Bash were checked locally. Neither the new hosted job nor PowerShell ran. |

### Interpreting a passing matrix

The expected diagram errors comprised nine in Heavy, eight in Complete and one external include. Migration did not expand that allowlist. Six math errors remained. Four belonged to err-002, err-003, err-006 and opt-002. In Complete, Brave confirmed one full LaTeX document with `documentclass` and the B28 price case before and after the upgrade. A passing matrix did not establish that all formulas were correct.

[The SVG inspection](inspect-diagrams.js) used fresh exports at 390 × 900 and 1350 × 900 in both themes. After scrolling to a figure, the check waited six frames for mounting. It inspected 80 unique IDs, nonzero dimensions, label presence and bounds. An overhang above 1 CSS px or an intersection above 22% of the smaller rectangle with both dimensions above 1 px required review.

All 320 observations passed. D028, D032, D051 and D079 contained 12, 8, 14 and 17 text elements respectively. No foreignObject elements were present. Screenshots were sampled, including D051 and D091. Geometry alone cannot verify meaning, text crossing a line, glyph shape or contrast in every color.

### Coverage and warnings

The Swift run covered 2,961 of 4,617 executable lines (64.13%). The compiler warned about two weak references at `tests/macos/AuditRegressionTests.swift:38,67`. Preserve the deallocation checks. A separate Rust run gave 86.57% line coverage for the core and 61.92% for ffi.rs. LLVM reported mismatched data for 14 functions, so the numbers were provisional.

The local linker reported two missing search paths and a macOS 14 Testing.framework against the macOS 13 target. No physical macOS 13 system was tested. Excluding docs removed a SwiftPM audit-file warning. A clean checkout could still warn about a missing target directory before the first Cargo run.

### Reproduce the historical measurements

Run from the application root on macOS with the corresponding revision and tools. The package target recreates the specified app in a temporary directory. The reproducer records actual output. Its observations are not golden expectations for later releases.

```sh
set -eu
out=$(mktemp -d)
make release
make package APP="$out/mdvu.app"
exe="$out/mdvu.app/Contents/MacOS/mdvu"
python3 docs/audits/2026-12-26/reproduce.py "$exe" > "$out/observations.json"
python3 scripts/test-cli.py "$exe"
python3 scripts/test-macos-system.py "$exe" --timer-only --output "$out/matrix"
python3 scripts/test-macos-system.py "$exe" --timer-only \
  --fixture test-diagrams.md --fixture runtime/dependency-upgrades.md \
  --fixture runtime/plantuml-stdlib.md --audit-script tests/ui/check-content.js \
  --output "$out/content"
MDVU_CACHE_DIR="$out/empty-cache" "$exe" --standalone \
  -o "$out/catalogue.html" tests/fixtures/test-diagrams.md
MDVU_BENCHMARK_RUNS=13 "$exe" --benchmark tests/fixtures/test-heavy.md
printf '%s\n' "$out"
```

Open the resulting catalogue in Brave, wait for the engines and run [inspect-diagrams.js](inspect-diagrams.js) in the page context. Check `count`, `unique`, `passed`, `flagged` and `rows`. Reload for each theme and width. Start with an empty export cache so that a previous SVG cannot hide a change.

### Original order of work

1. Cover B01–B04 and B28 in regular HTML, standalone output and TOC. Change one parsing stage at a time.
2. Align file choice in B21 and test delayed notifications and process termination in B22–B24. Exercise switching, history, file updates, unlock and redraw.
3. Align links and IDs across Rust, Swift and the browser. Automate geometry, required labels, math and exact expected errors.
4. Measure O01–O05 and P01–P06 on controlled inputs. Keep improvements only with output equivalence and repeatable results. Run both native CI matrices before release.
