#!/bin/zsh
# build-app.sh — build Nidus.app into ./build (release, this Mac's
# architecture, ad-hoc signed). Usage: Scripts/build-app.sh [--open]
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT"

# One build at a time: a second run would delete the app while the first one
# signs or opens it.
mkdir -p build
LOCK="$ROOT/build/.build-app.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
    echo "Another build-app.sh is already running. Wait for it to finish (or delete $LOCK if none is)." >&2
    exit 1
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# Managed runners can forbid SwiftPM's nested sandbox. Opt out only when
# explicitly requested; the app still builds in the caller's own sandbox.
BUILD_FLAGS=()
if [[ "${NIDUS_DISABLE_PACKAGE_SANDBOX:-0}" == 1 ]]; then
    BUILD_FLAGS+=(--disable-sandbox)
fi
if [[ -n "${NIDUS_BUILD_DEBUG_INFO:-}" ]]; then
    BUILD_FLAGS+=(-debug-info-format "$NIDUS_BUILD_DEBUG_INFO")
fi
swift build "${BUILD_FLAGS[@]}" -c release --product Nidus --jobs "${NIDUS_BUILD_JOBS:-2}"
BIN="$(swift build "${BUILD_FLAGS[@]}" -c release --product Nidus --show-bin-path)/Nidus"

APP="$ROOT/build/Nidus.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Nidus"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# The strict-session watcher's launchd job (StrictKeepAlive.swift), where
# SMAppService.agent looks for it.
mkdir -p "$APP/Contents/Library/LaunchAgents"
cp "$ROOT/Resources/local.sam.nidus.keepalive.plist" "$APP/Contents/Library/LaunchAgents/"
# The build number is the commit count: it only goes up, so every build
# installed reads differently in Finder and About, and it names its commit.
BUILD=$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 0)
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"

# The icon: an Icon Composer document, Nidus's own in Solanum's product
# family (amber tile, the broken ring, five ribbons; Scripts/render-icon.swift
# draws the layer), compiled. actool is given absolute paths only (its helper
# resolves relative ones against wherever another run started it).
ICON="$ROOT/Resources/AppIcon.icon"
if [ -d "$ICON" ]; then
    WORK="$(mktemp -d "${TMPDIR:-/private/tmp}/nidus-icon.XXXXXX")"
    cp -R "$ICON" "$WORK/AppIcon.icon"
    xcrun actool "$WORK/AppIcon.icon" --compile "$APP/Contents/Resources" \
        --app-icon AppIcon --output-partial-info-plist "$WORK/partial.plist" \
        --platform macosx --minimum-deployment-target 27.0 --target-device mac \
        --output-format human-readable-text >/dev/null || echo "warning: icon not compiled"
    rm -rf "$WORK"
fi

# The Shortcuts actions: Xcode extracts their metadata into the bundle, and
# SwiftPM doesn't, so this does. Before signing, which seals Resources.
"$ROOT/Scripts/appintents-metadata.sh" "$APP"

# The widgets (Widget/NidusWidget.swift): an app
# extension, which SwiftPM doesn't build, so swiftc does, with the one Core
# file it shares. Its version follows the app's. Its entry point is
# Foundation's _NSExtensionMain, as Xcode links every app extension (Apple's
# Weather widget and every third-party widget on this Mac do): with Swift's
# own main as the entry, ExtensionFoundation traps at launch
# (EXC_BREAKPOINT in _EXRunningExtension._shared). @main stays: it names the
# widget bundle, which _NSExtensionMain finds.
WIDGET="$APP/Contents/PlugIns/NidusWidget.appex"
mkdir -p "$WIDGET/Contents/MacOS"
xcrun swiftc -O -parse-as-library -application-extension -module-name NidusWidget \
    -target "$(uname -m)-apple-macos27.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    "$ROOT/Widget/NidusWidget.swift" "$ROOT/Sources/Nidus/Core/WidgetSnapshot.swift" \
    "$ROOT/Sources/Nidus/App/SolanumTokens.swift" \
    "$ROOT/Sources/Nidus/App/ActivityFocusDialFace.swift" \
    "$ROOT/Sources/Nidus/App/ActivityFocusDialCompact.swift" \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -o "$WIDGET/Contents/MacOS/NidusWidget"
cp "$ROOT/Widget/Info.plist" "$WIDGET/Contents/Info.plist"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$WIDGET/Contents/Info.plist"

# Signed with "Solanum Code Signing" when this Mac has that certificate (a
# self-signed one in the login keychain): the signature then names the
# certificate rather than this exact build, so macOS keeps the permissions it
# granted (microphone, browser control) across updates. Without it, ad-hoc,
# as anyone building from source gets.
IDENTITY=$(security find-certificate -c "Solanum Code Signing" -Z 2>/dev/null | awk '/SHA-1/ {print $3; exit}' || true)
# The extension first, sandboxed, with the same identity: the app's
# signature then seals it.
SIGN_AS="${IDENTITY:--}"
codesign --force --sign "$SIGN_AS" --entitlements "$ROOT/Widget/NidusWidget.entitlements" "$WIDGET" >/dev/null
codesign --force --sign "$SIGN_AS" "$APP" >/dev/null

# The widget must start at _NSExtensionMain and be sandboxed, or macOS
# refuses or crashes it; fail the build rather than ship one that can't run.
WIDGET_BIN="$WIDGET/Contents/MacOS/NidusWidget"
# (Each tool's output is read whole first: with pipefail, grep -q closing
# the pipe early would fail the check.)
WIDGET_SYMBOLS=$(nm -m "$WIDGET_BIN")
if [[ "$WIDGET_SYMBOLS" != *"external _NSExtensionMain"* ]]; then
    echo "error: the widget does not link _NSExtensionMain as its entry point" >&2
    exit 1
fi
WIDGET_ENTITLEMENTS=$(codesign -d --entitlements - --xml "$WIDGET" 2>/dev/null || true)
if [[ "$WIDGET_ENTITLEMENTS" != *"com.apple.security.app-sandbox"* ]]; then
    echo "error: the widget is not signed with the app sandbox entitlement" >&2
    exit 1
fi
echo "Built $APP"
[[ "${1:-}" == "--open" ]] && open "$APP"
exit 0
