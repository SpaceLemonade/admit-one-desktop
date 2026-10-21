#!/bin/bash
# The app icon, the film-strip ticket, exported from its drawings in tool/brand/ (plain SVG, the
# lettering already turned into outlines, so they render the same anywhere).
#   tool/make-brand.sh        (needs rsvg-convert and ImageMagick 7; run from anywhere)
# Writes assets/icon/admit-one.png (the Linux icon) and the Android launcher icons.
# The marquee logo in the top bar and on the splash is drawn by the app (lib/widgets/marquee_logo.dart).
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
B=tool/brand
R=android/app/src/main/res
rsvg-convert -w 512 -h 512 $B/app-icon.svg | magick - -strip assets/icon/admit-one.png
# Older Android launchers: a square picture with no transparency, which they shape themselves.
for d in mdpi:80 hdpi:120 xhdpi:160 xxhdpi:240 xxxhdpi:320; do
  rsvg-convert -w ${d#*:} -h ${d#*:} $B/app-icon-square.svg | magick - -alpha off -strip $R/mipmap-${d%%:*}/ic_launcher.png
done
# Android 8 and later: the ticket over the olive ground (ic_launcher_background.xml), and its outline
# for themed icons.
rsvg-convert -w 432 -h 432 $B/android-foreground.svg | magick - -strip $R/drawable-nodpi/ic_launcher_foreground.png
rsvg-convert -w 432 -h 432 $B/android-monochrome.svg | magick - -strip $R/drawable-nodpi/ic_launcher_monochrome.png
echo "app icons written"
