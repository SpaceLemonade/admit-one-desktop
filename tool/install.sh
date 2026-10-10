#!/bin/bash
# Install Blockbuster for this user, so it starts from the app launcher like any other program.
#   tool/install.sh            install the release build that is already in build/
#   tool/install.sh --build    build the release first, then install
#                              (flutter build linux --release --no-tree-shake-icons)
#   tool/install.sh --remove   take it out again (the emulator launcher is put back)
# What it does (no root needed; safe to run again after every build):
#   ~/.local/share/blockbuster/                     the app (a copy of build/linux/x64/release/bundle)
#   ~/.local/bin/blockbuster                        link to it, so `blockbuster` works in a terminal
#   ~/.local/share/applications/blockbuster.desktop the launcher entry
#   ~/.local/share/icons/hicolor/512x512/apps/blockbuster.png   the ticket icon (assets/icon/)
# The older launcher that starts the Android emulator version is kept as `blockbuster-emulator`.
# The launcher sets none of the BLOCKBUSTER_* test switches: the app starts as a user would see it.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
BUNDLE=build/linux/x64/release/bundle
APP=$HOME/.local/share/blockbuster
BIN=$HOME/.local/bin
DESKTOP=$HOME/.local/share/applications/blockbuster.desktop
ICON=$HOME/.local/share/icons/hicolor/512x512/apps/blockbuster.png
WMCLASS=com.spacelemonade.blockbuster

refresh() { command -v update-desktop-database >/dev/null && update-desktop-database -q "$HOME/.local/share/applications" || true; }

if [ "${1:-}" = "--remove" ]; then
  [ -L "$BIN/blockbuster" ] && rm -f "$BIN/blockbuster"
  rm -rf "$APP" "$ICON" "$DESKTOP"
  if [ -f "$BIN/blockbuster-emulator" ] && [ ! -e "$BIN/blockbuster" ]; then
    mv "$BIN/blockbuster-emulator" "$BIN/blockbuster"
    echo "Removed. 'blockbuster' starts the emulator version again (it has no launcher entry now)."
  else
    echo "Removed."
  fi
  refresh
  exit 0
fi

if [ "${1:-}" = "--build" ]; then
  # the full icon font: the trimmed one drew wrong and missing icons in the real window
  flutter build linux --release --no-tree-shake-icons
fi
[ -x "$BUNDLE/blockbuster" ] || { echo "No release build at $BUNDLE. Run: tool/install.sh --build" >&2; exit 1; }
FONT=$BUNDLE/data/flutter_assets/fonts/MaterialIcons-Regular.otf
if [ ! -f "$FONT" ] || [ "$(stat -c %s "$FONT")" -lt 500000 ]; then
  echo "This build has the trimmed icon font, which shows wrong icons. Rebuild with: tool/install.sh --build" >&2
  exit 1
fi
if pgrep -f "^$APP/blockbuster" >/dev/null; then
  echo "Blockbuster is running from $APP. Close it, then run this again." >&2
  exit 1
fi

mkdir -p "$BIN" "$(dirname "$DESKTOP")" "$(dirname "$ICON")"

# the app: copied beside the old one and swapped in, so a failed copy never leaves half an install
rm -rf "$APP.new"
cp -a "$BUNDLE" "$APP.new"
rm -rf "$APP.old"
[ -e "$APP" ] && mv "$APP" "$APP.old"
mv "$APP.new" "$APP"
rm -rf "$APP.old"

# `blockbuster` used to be a script that starts the Android emulator version: keep it under a new name
if [ -f "$BIN/blockbuster" ] && [ ! -L "$BIN/blockbuster" ]; then
  if [ -e "$BIN/blockbuster-emulator" ]; then
    echo "Both $BIN/blockbuster (a file) and blockbuster-emulator exist; not overwriting either. Move one away and run again." >&2
    exit 1
  fi
  mv "$BIN/blockbuster" "$BIN/blockbuster-emulator"
  echo "Kept the emulator launcher as: blockbuster-emulator"
fi
ln -sfn "$APP/blockbuster" "$BIN/blockbuster"

install -m 644 assets/icon/blockbuster.png "$ICON"
cat > "$DESKTOP" <<ENTRY
[Desktop Entry]
Type=Application
Name=Blockbuster
Comment=Films and shows from the home media server
Exec=$APP/blockbuster
Icon=$ICON
Terminal=false
Categories=AudioVideo;Video;Player;
StartupWMClass=$WMCLASS
StartupNotify=true
ENTRY
refresh
echo "Installed $(git describe --always --dirty 2>/dev/null || echo build) to $APP"
echo "Start it from the app launcher (Blockbuster) or with: blockbuster"
