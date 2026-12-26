#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
cd "$ROOT"

usage() {
    cat <<'EOF'
Usage: ./build.sh [command]

Commands:
  app        Build an optimized app for this Mac (default)
  universal  Build an arm64+x86_64 app
  archive    Build test packages without notarization
  signed-archive  Sign and notarize the DMG and ZIPs in dist/signed
  debug      Build the debug executable
  release    Build the optimized executable
  test       Run unit tests
  check      Run unit and visual regression tests
  install    Install into /Applications, falling back to ~/Applications
  publish    Validate six CI packages; publish from develop with --yes
  windows    Cross-build the Windows x64 portable ZIP
  clean      Remove build and distribution products

Signing overrides for app/universal/archive:
  SIGN_IDENTITY="Developer ID Application: Name (TEAMID)"
  CODESIGN_OPTIONS="--options runtime --timestamp"
EOF
}

command=${1:-app}

case "$command" in
    app)       exec make app ;;
    universal) exec make universal ;;
    archive)   exec make archive ;;
    signed-archive) exec make signed-archive ;;
    publish)
        shift
        exec "$ROOT/scripts/publish-release.sh" "$@"
        ;;
    windows)
        shift
        exec "$ROOT/scripts/build-windows.sh" "$@"
        ;;
    debug)     exec make ;;
    release)   exec make release ;;
    test)      exec make test ;;
    check)     make check; exec make visual-test ;;
    install)   exec make install ;;
    clean)     exec make clean ;;
    help|-h|--help) usage ;;
    *)
        echo "Unknown command: $command" >&2
        usage >&2
        exit 2
        ;;
esac
