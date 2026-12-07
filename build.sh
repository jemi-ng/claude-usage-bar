#!/bin/bash
# Builds "Claude Usage Bar.app".
#   ./build.sh              build only (into ./build)
#   ./build.sh --install    build, copy to /Applications and open it
#   ./build.sh --uninstall  quit the app and remove it, its saved data and settings
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Claude Usage Bar"
INSTALLED="/Applications/$APP_NAME.app"

case "${1:-}" in
  ""|--install|--uninstall) ;;
  -h|--help) sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "Unknown option: $1  (try --help)" >&2; exit 1 ;;
esac

if [ "${1:-}" = "--uninstall" ]; then
  pkill -x ClaudeUsageBar 2>/dev/null || true
  rm -rf "$INSTALLED"
  rm -rf "$HOME/Library/Application Support/ClaudeUsageBar"
  defaults delete local.claude-usage-bar 2>/dev/null || true
  echo "Removed $INSTALLED and its data. Your Claude Code login is untouched."
  exit 0
fi

if [ "$(uname -s)" != "Darwin" ]; then
  echo "This app only runs on macOS." >&2; exit 1
fi
if ! command -v swift >/dev/null 2>&1; then
  echo "Swift isn't installed. Run:  xcode-select --install   then run this script again." >&2
  exit 1
fi
if ! command -v claude >/dev/null 2>&1; then
  echo "Note: Claude Code ('claude') wasn't found. The app needs it to be installed and logged in." >&2
  echo "      Install: https://claude.com/claude-code  (or: brew install --cask claude-code)" >&2
fi

swift build -c release

APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/ClaudeUsageBar "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"   # ad-hoc signature, enough to run on the Mac that built it
echo "Built $APP"

if [ "${1:-}" = "--install" ]; then
  pkill -x ClaudeUsageBar 2>/dev/null || true
  sleep 1
  rm -rf "$INSTALLED"
  cp -R "$APP" /Applications/
  open "$INSTALLED"
  echo "Installed and opened $INSTALLED"
fi
