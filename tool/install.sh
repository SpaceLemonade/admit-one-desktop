#!/bin/bash
# Install Admit One for this user, so it starts from the app launcher like any other program.
#   tool/install.sh            install the release build that is already in build/
#   tool/install.sh --build    build the release first, then install
#                              (flutter build linux --release --no-tree-shake-icons)
#   tool/install.sh --remove   take it out again
# What it does (no root needed; safe to run again after every build):
#   ~/.local/share/admit-one/                     the app (a copy of build/linux/x64/release/bundle)
#   ~/.local/bin/admit-one                        link to it, so `admit-one` works in a terminal
#   ~/.local/share/applications/admit-one.desktop the launcher entry
#   ~/.local/share/icons/hicolor/512x512/apps/admit-one.png   the ticket icon (assets/icon/)
# The launcher sets none of the ADMITONE_* test switches: the app starts as a user would see it.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
BUNDLE=build/linux/x64/release/bundle
APP=$HOME/.local/share/admit-one
BIN=$HOME/.local/bin
DESKTOP=$HOME/.local/share/applications/admit-one.desktop
ICON=$HOME/.local/share/icons/hicolor/512x512/apps/admit-one.png
WMCLASS=com.spacelemonade.admitone

refresh() { command -v update-desktop-database >/dev/null && update-desktop-database -q "$HOME/.local/share/applications" || true; }

if [ "${1:-}" = "--remove" ]; then
  # only our own link is removed: a file of the same name that this script did not make is left alone
  [ -L "$BIN/admit-one" ] && [ "$(readlink "$BIN/admit-one")" = "$APP/admit-one" ] && rm -f "$BIN/admit-one"
  rm -rf "$APP" "$ICON" "$DESKTOP"
  echo "Removed."
  refresh
  exit 0
fi

if [ "${1:-}" = "--build" ]; then
  # the full icon font: the trimmed one drew wrong and missing icons in the real window
  flutter build linux --release --no-tree-shake-icons
fi
[ -x "$BUNDLE/admit-one" ] || { echo "No release build at $BUNDLE. Run: tool/install.sh --build" >&2; exit 1; }
FONT=$BUNDLE/data/flutter_assets/fonts/MaterialIcons-Regular.otf
if [ ! -f "$FONT" ] || [ "$(stat -c %s "$FONT")" -lt 500000 ]; then
  echo "This build has the trimmed icon font, which shows wrong icons. Rebuild with: tool/install.sh --build" >&2
  exit 1
fi
if pgrep -f "^$APP/admit-one" >/dev/null; then
  echo "Admit One is running from $APP. Close it, then run this again." >&2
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

# never overwrite something else that happens to be called admit-one
if [ -e "$BIN/admit-one" ] && [ ! -L "$BIN/admit-one" ]; then
  echo "$BIN/admit-one already exists and is not a link made by this script. Move it away and run again." >&2
  exit 1
fi
ln -sfn "$APP/admit-one" "$BIN/admit-one"

install -m 644 assets/icon/admit-one.png "$ICON"
cat > "$DESKTOP" <<ENTRY
[Desktop Entry]
Type=Application
Name=Admit One
Comment=Films and shows from the home media server
Exec=$APP/admit-one
Icon=$ICON
Terminal=false
Categories=AudioVideo;Video;Player;
StartupWMClass=$WMCLASS
StartupNotify=true
ENTRY
refresh
echo "Installed $(git describe --always --dirty 2>/dev/null || echo build) to $APP"
echo "Start it from the app launcher (Admit One) or with: admit-one"
