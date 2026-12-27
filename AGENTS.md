# Working on MDVu

MDVu is a native Markdown reader with a shared Rust engine. Run commands from the repository root. Start with `git status --short --branch` and `git worktree list`. Keep any existing user changes. A normal clone contains all source, fixtures and offline engines. No Codex configuration, sibling checkout or npm install is required to build the app.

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

## macOS

Use macOS 13+ with the Swift 6 toolchain and Apple developer tools. Build the whole bundle so the Rust library and resources are present.

```sh
make test SWIFT_TEST_ARGS=--no-parallel
make app
python3 scripts/test-cli.py dist/mdvu.app/Contents/MacOS/mdvu
python3 scripts/test-macos-system.py --timer-only --fixture test-onescreen.md
```

Omit `--fixture` for the full matrix. For diagram changes also run `python3 scripts/test-macos-system.py --timer-only --fixture test-diagrams.md --audit-script tests/ui/check-content.js --output test-results/catalogue`. Timer mode checks behavior without screenshots or frame measurements. For `make visual-test` use Pillow and an unlocked desktop. Inspect differences before updating any reference, including native toolbar geometry across SDKs.

## Windows

Use x64 Windows, MSVC C++ build tools, Windows SDK, Rust and WebView2. Run PowerShell from the checkout. The packaging script verifies its pinned WiX download.

```powershell
cargo test --locked --workspace
.\build.ps1 app
python scripts/test-cli.py dist/windows/mdvu.exe
.\scripts\test-windows-system.ps1 -TimerOnly -FixtureFilter test-onescreen.md
```

Omit `-FixtureFilter` for the full matrix. Use the clean Windows CI job for MSI install, launch, switching and uninstall in both scopes. The installer test modifies the machine. On a shared Windows host, use a temporary portable copy and keep the installed version and associations intact. Cross-compiling the ZIP does not exercise WebView2 or the MSI.

## Before handoff

- Keep build products in `.build/`, `target/` and `dist/`. Put local evidence under `test-results/`. Keep private tooling settings outside Git. Check `git diff --check` and inspect the files being committed.
- Use `feature/*` for work that needs push CI. Target `develop` for routine PRs. Before merging an MDVu or website PR, verify that CI passed on its **current head SHA**. One completed CodeRabbit review of the current changes is enough. If CodeRabbit is unavailable in CI, run it locally. If the local CLI is unavailable, use the CI review alone. If both are unavailable, including due to rate limits, proceed once the required CI tests pass. Recheck after each push.
- Report which build, platform and tests you actually ran. Distinguish timer checks, visual comparison and installer tests. Keep [README](README.md) and [architecture](ARCHITECTURE.md) consistent with shipped behavior. Historical audits describe their recorded commits.
- Release work is separate. Follow [the release procedure](ARCHITECTURE.md#publishing-a-release) when requested. The [website](https://github.com/stpork/stpork.github.io) has its own checkout, instructions and CI.
