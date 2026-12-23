#!/bin/sh
# Installs Router into Applications and opens it:
#   curl -fsSL https://raw.githubusercontent.com/exgota/router/main/install.sh | sh
set -eu
[ "$(uname -m)" = arm64 ] || { echo "Router needs a Mac with Apple silicon." >&2; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || { echo "Router needs macOS 15 or later." >&2; exit 1; }
address="${ROUTER_ADDRESS:-https://github.com/exgota/router/releases/latest/download}"
folder=/Applications
[ -w "$folder" ] || { folder="$HOME/Applications"; mkdir -p "$folder"; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
curl -fsSL -o Router.zip "$address/Router.zip"
curl -fsSL -o SHA256SUMS.txt "$address/SHA256SUMS.txt"
grep ' Router\.zip$' SHA256SUMS.txt | shasum -a 256 -c - >/dev/null || { echo "The download is damaged." >&2; exit 1; }
ditto -x -k Router.zip .
codesign --verify --deep --strict Router.app
if [ -e "$folder/Router.app" ] && [ "$(defaults read "$folder/Router.app/Contents/Info" CFBundleIdentifier)" != com.exgota.router ]; then
    echo "Another app called Router is in $folder. Rename or move it first." >&2
    exit 1
fi
osascript -e 'if application id "com.exgota.router" is running then tell application id "com.exgota.router" to quit' >/dev/null 2>&1 || true
rm -rf "$folder/Router.app"
ditto Router.app "$folder/Router.app"
open "$folder/Router.app"
echo "Router is in $folder. Look for it in the menu bar."
