# Working on MDVu

MDVu is a native Markdown reader with a shared Rust engine. Run commands from the repository root. Start with `git status --short --branch` and `git worktree list`. Keep any existing user changes. A normal clone contains all source, fixtures and offline engines. No agent configuration, sibling checkout or npm install is required to build the app.

## First checks

Use stable Rust with Cargo, rustfmt and Clippy, Python 3.11+ and Node.js. See [CI](.github/workflows/ci.yml) for the exact toolchains used to package releases. On Windows use `python` if `python3` is unavailable.

```sh
cargo test --locked -p mdvu-core
cargo fmt --all -- --check
cargo clippy --locked -p mdvu-core --all-targets -- -D warnings
python3 -m unittest discover -s tests -p 'test_*.py'
```

The Python suite also runs the Node tests, checks generated reader policy and verifies compressed engine hashes. For a small fix, run the relevant regression first, then the shared checks and affected native suites.

## Where to change things

| Area | Source and tests |
|---|---|
| Parsing, escaping, HTML, navigation | `src/core/src/` and `src/core/tests/`. Keep the C header in `src/core/include/` and the Swift bridge in sync with exported functions. |
| Reading, search, diagrams and styles | `assets/`, `tests/ui/` and `tests/fixtures/`. Check both WebKit and WebView2 when changing shared behavior. |
| macOS | `src/macos/` and `tests/macos/`. AppKit owns windows and commands. SwiftPM bundles the WebKit resources. |
| Windows | `src/windows/`, `packaging/windows/` and `scripts/test-windows-*.ps1`. The native host and browser shell share the UI. |
| File types and reader policy | Edit `scripts/reader-policy.json` or `assets/document-policy.html` and run `python3 scripts/generate-reader-policy.py`. Check associations on both platforms. |
| Offline engines | Use [the renderer update procedure](ARCHITECTURE.md#updating-embedded-renderers). Keep the locks, manifest, adapters and `assets/*.br` together. |

## Pick a reproduction before editing

| Symptom | Compare | Regression to keep |
| --- | --- | --- |
| Incorrect heading or link | Rust `--toc` JSON, generated HTML IDs and the mounted sidebar | Multiline heading, duplicate slug, escaped fragment and a second file with the same basename |
| Find skips a match | Search before and after the code block scrolls into view | Keep selection through highlighting, replace the query rapidly, then clear it |
| Wrong diagram colors | Cold render, warm cache hit, theme toggle and standalone export | Same source and two resolved themes in a private cache directory |
| File stops refreshing | In-place edit, replacement save and switch to another file before the delayed callback | Only the active document generation may redraw |
| Wrong installer or identifier | Check `version.txt`, bundle metadata and Windows package templates | `com.st.mdvu` identifies the Mac app and the WinGet package. Do not infer publication from a generated manifest. |

For a shared rendering change, reduce the example to a small fixture before running the native matrices. Retain the original failing input in a test. Keep screenshots and performance evidence tied to their renderer, SDK and revision.

## Shared contracts

- Both hosts enter the Rust pipeline through `src/core/src/lib.rs`. Keep `parser::Headings` aligned with `headingTitle` and `headingSlug` in `assets/app.js`. Compare CLI `--toc` with the actual DOM for duplicate IDs, multiline headings, image labels and footnotes.
- A pending figure belongs to the source, renderer and resolved theme used by `compute_diagram_cache_key`. Preserve them through lazy dispatch. Keep the system-theme fallback for standalone HTML. Use `DiagramCache` for validated, bounded SVG storage and isolate probes with `MDVU_CACHE_DIR`.
- Find keeps text nodes even outside the marked window. Defer replacement of code with hits until Clear. Recheck virtual chunks held by a current mark on Next or Clear. Disconnect observers and cancel outstanding diagram jobs when replacing the article. Run `node --test tests/ui/*.test.cjs tests/ui/*.test.mjs` and the WebKit diagram tests.
- Content audits inspect mounted SVGs. Also run `tests/ui/check-visible-diagrams.js` as the native audit script on Heavy and the catalogue to check real scroll-driven mounting and release. A cache hit alone proves neither.
- Keep Cargo output paths and packaging inputs identical. macOS Make and universal targets consume the checkout's `target/`. The Windows shell driver passes its selected target directory to Cargo and reads the EXE there. Use the local release Mac for Developer ID signing, notarization and Store signing. CI produces test artifacts only. Only when asked to prepare a release, `./build.sh publish` previews six packages from successful CI for a clean `develop` SHA. It contacts GitHub. Keep signing credentials out of Actions. The live `--yes` path also promotes the approved revision to `main`, tags, publishes, updates the tap and website and advances the development version. It requires explicit release authorization.

## macOS

Use macOS 13+ with the Swift 6 toolchain and Apple developer tools. Build the whole bundle so the Rust library and resources are present.

```sh
make test SWIFT_TEST_ARGS=--no-parallel
make app
python3 scripts/test-cli.py dist/mdvu.app/Contents/MacOS/mdvu
python3 scripts/test-macos-system.py --timer-only --fixture test-onescreen.md
```

For the missing-engine CLI regression, use the local universal build from `./build.sh universal`. Its Rust library enables `bundle-assets`, and the matching package supplies external Brotli files. A plain `make app` embeds those assets and skips that case. Passing only `BUNDLE_ASSETS=1` to the packaging step creates a misleading test because the embedded copies still work. Use disposable builds for tests that deliberately remove resources. Leave signed release bundles intact. If a deliberately damaged copy of a signed app times out, record that separately from a normal export failure. First verify an unmodified export, then reproduce with a local ad-hoc build that loads external resources.

Omit `--fixture` for the full matrix. For diagram changes also run `python3 scripts/test-macos-system.py --timer-only --fixture test-diagrams.md --audit-script tests/ui/check-content.js --output test-results/catalogue`. Timer mode checks behavior without screenshots or frame measurements. For `make visual-test` use Pillow and an unlocked desktop. Inspect differences before updating any reference, including native toolbar geometry across SDKs.

`src/macos/main.swift` validates CLI modes before AppKit. Keep snapshot layout isolated from saved preferences. In `DocumentWindowController`, check the render generation before applying asynchronous results, preserve the current width and dialect choice, and keep the same file's watcher alive across rename gaps. Exercise these paths with `make test SWIFT_TEST_ARGS="--no-parallel --filter DocumentLifecycleTests"`.

## Windows

Use x64 Windows, MSVC C++ build tools, Windows SDK, Rust and WebView2. Run PowerShell from the checkout. The packaging script verifies its pinned WiX download.

```powershell
cargo test --locked --workspace
.\build.ps1 app
python scripts/test-cli.py dist/windows/mdvu.exe
.\scripts\test-windows-system.ps1 -TimerOnly -FixtureFilter test-onescreen.md
```

Omit `-FixtureFilter` for the full matrix. Use the clean Windows CI job for MSI install, launch, switching and uninstall in both scopes. The installer test modifies the machine. On a shared Windows host, use a temporary portable copy and keep the installed version and associations intact. Cross-compiling the ZIP does not exercise WebView2 or the MSI.

`src/windows/src/main.rs` owns the event loop and generation checks. Keep its IPC paired with `shell.js`. Deliver the initial system theme with shell readiness. A stale vault scan must neither populate nor release a newer scan. Exercise rapid Find commands and zoom commits with `node --test tests/ui/windows-*.test.cjs` from a POSIX shell.

Run `.\tests\windows\RunnerIsolation.ps1` from the repository root to exercise startup, smoke and system runner teardown without installing the app. Use an interactive Windows session for window assertions, including timer mode. SSH session zero can report DOM success without a native window handle. Keep runner profiles private, restore environment changes on error and remove only directories allocated by that invocation.

## Before handoff

- Keep build products in `.build/`, `target/` and `dist/`. Put local evidence under `test-results/`. Keep private tooling settings outside Git. Check `git diff --check` and inspect the files being committed.
- Use `feature/*` for work that needs push CI. Target `develop` for routine PRs. Before merging an MDVu or website PR, verify that CI passed on its **current head SHA**. One completed CodeRabbit review of the current changes is enough. If CodeRabbit is unavailable in CI, run it locally. If the local CLI is unavailable, use the CI review alone. If both are unavailable, including due to rate limits, proceed once the required CI tests pass. Recheck after each push.
- Report which build, platform and tests you actually ran. Distinguish timer checks, visual comparison and installer tests. Keep [README](README.md) and [architecture](ARCHITECTURE.md) consistent with shipped behavior. Historical audits describe their recorded commits.
- Release work is separate. Follow [the release procedure](ARCHITECTURE.md#publishing-a-release) when requested. The [website](https://github.com/stpork/stpork.github.io) has its own checkout, instructions and CI.
- Recheck these contracts when changing reader lifetimes, packaging inputs or native probes. Keep run-specific evidence in [the review state](docs/audits/STATE.md) and [decision history](docs/audits/HISTORY.md).
