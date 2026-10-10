#!/bin/bash
# The app's logo artwork, generated from the flat ticket drawing (assets/brand/ticket-flat.png):
# the ticket as aged, creased card (tool/worn-ticket.sh), tilted, with a soft shadow.
#   tool/make-brand.sh        (needs ImageMagick 7; run from anywhere)
# Writes assets/brand/ticket.png (the top bar's logo) and assets/icon/admit-one.png (the app icon).
# The TV app's tools/branding/make-branding.sh makes the same ticket for its own icon, banner and bar.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
TILT=-10
tool/worn-ticket.sh assets/brand/ticket-flat.png "$T/worn.png"
magick "$T/worn.png" -background none -rotate $TILT +repage "$T/tilted.png"
# top bar: the tilted ticket with its shadow, trimmed close so it fills the bar's height
magick "$T/tilted.png" \( +clone -background black -shadow 55x8+2+8 \) +swap -background none -layers merge +repage -trim +repage -strip assets/brand/ticket.png
# app icon: the same ticket on the olive tile (the tile's shape comes from the flat icon)
magick assets/icon/admit-one-flat.png -alpha extract "$T/tile-mask.png"
magick -size 512x512 radial-gradient:'#3d4034'-'#262720' "$T/tile-mask.png" -alpha off -compose copyopacity -composite "$T/tile.png"
magick "$T/tilted.png" -resize 452x \( +clone -background black -shadow 60x9+3+9 \) +swap -background none -layers merge +repage "$T/icon-ticket.png"
magick "$T/tile.png" "$T/icon-ticket.png" -gravity center -geometry +2+4 -compose over -composite \
  "$T/tile-mask.png" -alpha off -compose copyopacity -composite -strip assets/icon/admit-one.png
echo "brand artwork written"
