#!/bin/bash
# Builds Blinker.app into ./build.
# Usage: ./build.sh [--open | --install]
#   --open     launch the freshly built app
#   --install  copy it to /Applications (or ~/Applications if that isn't writable) and launch it
set -euo pipefail
cd "$(dirname "$0")"

if [[ $EUID -eq 0 && "${1:-}" == --install ]]; then
    echo "Please run this without sudo. Blinker installs and runs as your own user."
    exit 1
fi

swift build -c release -Xlinker -dead_strip

APP=build/Blinker.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Blinker "$APP/Contents/MacOS/Blinker"
# Strip local symbols only from the packaged executable, keeping the build
# product intact for debugging. Preserve every pixel size through 512 px.
strip -S -x "$APP/Contents/MacOS/Blinker"
icon_dir=$(mktemp -d)
trap 'rm -rf "$icon_dir"' EXIT
iconutil -c iconset Resources/AppIcon.icns -o "$icon_dir/AppIcon.iconset"
rm -f "$icon_dir/AppIcon.iconset/icon_512x512@2x.png" "$icon_dir/AppIcon.iconset/icon_256x256@2x.png"
iconutil -c icns "$icon_dir/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Blinker</string>
    <key>CFBundleIdentifier</key><string>io.github.guneysol.blinker</string>
    <key>CFBundleExecutable</key><string>Blinker</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.3</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <!-- Keep the prepared popup in memory with a smaller allocation footprint. -->
    <key>LSEnvironment</key>
    <dict>
        <key>MallocSpaceEfficient</key><string>1</string>
    </dict>
</dict>
</plist>
PLIST

# Ad-hoc signature with the hardened runtime: no code injection via DYLD_* variables, no
# unsigned libraries. Quiet "replacing existing signature"; failures still exit via set -e.
codesign --force --options runtime --sign - "$APP" 2>/dev/null
echo "Built $APP"

# Ask only the existing application instances to quit. NSRunningApplication
# keeps process identity across PID reuse. Leave a stuck app for the user.
stop_blinker() {
    swift scripts/stop-blinker.swift "$PWD/$APP" /Applications/Blinker.app "$HOME/Applications/Blinker.app"
}

install_blinker() {
    local dest existing
    target=""
    if [[ -w /Applications ]]; then dest=/Applications; else dest="$HOME/Applications"; fi
    # Update the existing copy in place. Never remove a second installation.
    for existing in /Applications/Blinker.app "$HOME/Applications/Blinker.app"; do
        [[ -e "$existing" || -L "$existing" ]] || continue
        if [[ -L "$existing" || "$(defaults read "$existing/Contents/Info" CFBundleIdentifier 2>/dev/null || true)" != io.github.guneysol.blinker ]]; then
            echo "Cannot verify $existing. Move it before installing." >&2
            return 1
        fi
        if [[ -n "${target:-}" ]]; then
            echo "Two Blinker copies found. Keep only the one you want to update." >&2
            return 1
        fi
        target="$existing"
        dest="${existing%/*}"
    done
    target="$dest/Blinker.app"
    mkdir -p "$dest"
    stage=$(mktemp -d "$dest/.blinker.XXXXXXXX")
    # On failure, restore the previous app. Leave the backup if recovery fails.
    trap 'if [[ -d "$stage/previous.app" ]]; then
              if [[ ! -e "$target" ]]; then mv "$stage/previous.app" "$target" || true; fi
          fi
          if [[ -d "$stage/previous.app" ]]; then
              echo "Previous copy saved at $stage/previous.app" >&2
          else
              rm -rf "$stage"
          fi
          rm -rf "$icon_dir"' EXIT
    ditto "$APP" "$stage/Blinker.app"
    codesign --verify --deep --strict "$stage/Blinker.app"
    stop_blinker
    if [[ -e "$target" ]]; then mv "$target" "$stage/previous.app"; fi
    mv "$stage/Blinker.app" "$target"
    if ! open "$target"; then
        mv "$target" "$stage/Blinker.app"
        exit 1
    fi
    trap 'rm -rf "$icon_dir"' EXIT
    rm -rf "$stage"
    echo "Installed $target. It's running in your menu bar now."
}

case "${1:-}" in
    --open) stop_blinker; open "$APP" ;;
    --install) install_blinker ;;
esac
