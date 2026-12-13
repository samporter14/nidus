#!/bin/zsh
# install.sh — installs Nidus in /Applications from the latest GitHub release,
# or updates it: run it again for a new version.
#
#   curl -fsSL https://raw.githubusercontent.com/samporter14/nidus/main/install.sh | zsh
#
# macOS only flags apps downloaded through a web browser, so Nidus installed
# this way opens without the "can't verify" prompt. You're trusting this
# script and the release it downloads, so read it first if you like: it's
# short.
#
# NIDUS_INSTALL_DIR installs somewhere else instead, without opening it (for
# testing this script).
set -euo pipefail

DIR="${NIDUS_INSTALL_DIR:-/Applications}"
APP="$DIR/Nidus.app"
URL="https://github.com/samporter14/nidus/releases/latest/download/Nidus.zip"
# What a real Nidus says it is (Resources/Info.plist).
BUNDLE_ID="local.sam.nidus"
EXECUTABLE="Nidus"

if [[ "$(uname -m)" != arm64 ]]; then
    echo "Nidus needs a Mac with Apple silicon (M1 or later)." >&2
    exit 1
fi
if (( $(sw_vers -productVersion | cut -d. -f1) < 27 )); then
    echo "Nidus needs macOS 27 or later." >&2
    exit 1
fi

# A copy of Nidus is whole: its Info.plist names Nidus's bundle identifier
# and executable, that executable is there, runs on Apple silicon, and the
# signature over all of it checks out.
plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null
}
is_nidus() {
    local app="$1"
    local exe="$app/Contents/MacOS/$EXECUTABLE"
    [[ -d "$app" && -f "$app/Contents/Info.plist" ]] || return 1
    [[ "$(plist_value "$app" CFBundleIdentifier)" == "$BUNDLE_ID" ]] || return 1
    [[ "$(plist_value "$app" CFBundleExecutable)" == "$EXECUTABLE" ]] || return 1
    [[ -f "$exe" && -x "$exe" ]] || return 1
    [[ "$(/usr/bin/file -b "$exe")" == *arm64* ]] || return 1
    /usr/bin/codesign --verify --strict "$app" 2>/dev/null || return 1
}

TMP="$(mktemp -d)"
# The update is staged beside the installed copy (same volume, so moving it
# in is one rename), and the installed copy is kept aside until the new one
# is in place and checks out. Anything that stops this script part way puts
# the old copy back.
STAGE="$DIR/.Nidus.app.update-$$"
BACKUP="$DIR/.Nidus.app.previous-$$"
cleanup() {
    rm -rf "$TMP" "$STAGE"
    if [[ -d "$BACKUP" ]]; then
        if [[ ! -e "$APP" ]]; then
            mv "$BACKUP" "$APP" && echo "Your previous Nidus was put back." >&2
        else
            rm -rf "$BACKUP"
        fi
    fi
}
trap cleanup EXIT
# Interrupted (^C, a closed Terminal): exit, so cleanup runs.
trap 'exit 1' INT TERM HUP
echo "Downloading Nidus…"
curl -fsSL "$URL" -o "$TMP/Nidus.zip"
ditto -x -k "$TMP/Nidus.zip" "$TMP"
if ! is_nidus "$TMP/Nidus.app"; then
    echo "The download isn't a complete, signed Nidus.app. Nothing was changed. Try again later." >&2
    exit 1
fi
# Never replace an app that only shares the name.
if [[ -e "$APP" && "$(plist_value "$APP" CFBundleIdentifier)" != "$BUNDLE_ID" ]]; then
    echo "$APP isn't Nidus (its bundle identifier differs). Move it aside, then run this again." >&2
    exit 1
fi
mkdir -p "$DIR"
rm -rf "$STAGE"
ditto "$TMP/Nidus.app" "$STAGE"
if ! is_nidus "$STAGE"; then
    echo "Nidus couldn't be copied into $DIR. Nothing was changed." >&2
    exit 1
fi

# Only the copy being replaced is quit: processes whose executable is
# exactly this copy's, compared as text. (pgrep -f would read the path as a
# pattern over whole command lines, so another copy could match.) Nidus
# takes the signal as ⌘Q. A strict session's watcher (`Nidus --keepalive`,
# run by launchd from the same executable) is left alone: it ignores the
# signal, sees the update permit, and waits for the new copy.
EXE="$APP/Contents/MacOS/Nidus"
target_pids() {
    ps -axo pid=,comm= | awk -v exe="$EXE" '{ pid = $1; sub(/^ *[0-9]+ /, ""); if ($0 == exe) print pid }' |
        while read -r pid; do
            case " $(ps -o args= -p "$pid" 2>/dev/null) " in
                *" --keepalive "*) ;;
                *) echo "$pid" ;;
            esac
        done
}
if [[ -n "$(target_pids)" ]]; then
    echo "Quitting the running Nidus…"
    # A strict session refuses to quit, except for an update: this permit
    # (Sources/Nidus/Core/StrictGuard.swift) lets this one quit through, and
    # the new copy picks the session up where it was.
    SUPPORT="$HOME/Library/Application Support/Nidus"
    mkdir -p "$SUPPORT" && touch "$SUPPORT/update-quit"
    kill -TERM $(target_pids) 2>/dev/null || true
    for _ in {1..20}; do
        [[ -z "$(target_pids)" ]] && break
        sleep 0.5
    done
    if [[ -n "$(target_pids)" ]]; then
        echo "Nidus is still running. Quit it from its menu (after a strict session ends), then run this again." >&2
        exit 1
    fi
fi

# Swap: the installed copy aside, the staged one in, and the old one gone
# only once the new one checks out where it now lives.
if [[ -e "$APP" ]]; then
    mv "$APP" "$BACKUP"
fi
if mv "$STAGE" "$APP" && is_nidus "$APP"; then
    rm -rf "$BACKUP"
else
    echo "The new Nidus didn't install." >&2
    rm -rf "$APP"
    # cleanup (on exit) puts the previous copy back.
    exit 1
fi
echo "Installed Nidus $(defaults read "$APP/Contents/Info" CFBundleShortVersionString) in $DIR."
if [[ -z "${NIDUS_INSTALL_DIR:-}" ]]; then
    open "$APP"
fi
