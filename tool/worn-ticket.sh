#!/bin/bash
# worn-ticket.sh <flat ticket png> <out png>: the flat ticket turned into aged, printed paper.
set -euo pipefail
SRC=$1; OUT=$2; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
W=1600; H=848                                    # work at twice the size, shrink at the end
magick "$SRC" -filter Lanczos -resize ${W}x${H}! "$T/src.png"
# the paper's outline, edges nibbled a little so they are not ruler-straight
magick "$T/src.png" -alpha extract "$T/alpha0.png"
magick -size ${W}x${H} xc: -seed 11 +noise Random -channel G -separate +channel -blur 0x5 -auto-level "$T/nib.png"
magick "$T/alpha0.png" -blur 0x2.2 \( "$T/nib.png" -evaluate multiply 0.34 -evaluate add 33% \) -compose minus_src -composite -threshold 4% -blur 0x0.7 "$T/alpha.png" 2>/dev/null \
  || cp "$T/alpha0.png" "$T/alpha.png"
magick "$T/alpha.png" "$T/alpha0.png" -compose darken -composite "$T/alpha.png"
# where the ink is (everything opaque that is not the orange stock)
magick "$T/src.png" -alpha off -fuzz 22% -fill white -opaque '#F56E0F' -fill black +opaque white -negate "$T/ink0.png"
magick "$T/ink0.png" "$T/alpha0.png" -compose multiply -composite "$T/ink.png"
# paper stock: the app's orange (it comes out within a few shades of #F56E0F), as card with fibres, blotches and darker, dirtier edges (every layer only darkens)
g() { local o="${@: -1}"; magick "${@:1:$#-1}" -colorspace Gray -alpha off "$o"; }
g -size ${W}x${H} xc: -seed 3 +noise Gaussian -motion-blur 0x14+8 -auto-level "$T/fib1.png"
g -size ${W}x${H} xc: -seed 4 +noise Gaussian -motion-blur 0x9+97 -auto-level "$T/fib2.png"
g -size ${W}x${H} -seed 21 plasma:fractal -blur 0x30 -auto-level "$T/blotch.png"
g -size ${W}x${H} xc: -seed 9 +noise Gaussian -auto-level "$T/grain.png"
magick "$T/alpha0.png" -blur 0x30 -level 50%,100% "$T/inner.png"                         # 1 in the middle, falling off at the edges
lvl() { magick "$1" -colorspace Gray -evaluate multiply "$2" -evaluate add "$3" "$4"; }   # squeeze a texture into a narrow range near white
lvl "$T/fib1.png" 0.14 90% "$T/m1.png"; lvl "$T/fib2.png" 0.10 93% "$T/m2.png"
lvl "$T/blotch.png" 0.30 74% "$T/m3.png"; lvl "$T/grain.png" 0.12 92% "$T/m4.png"; lvl "$T/inner.png" 0.30 70% "$T/m5.png"
magick -size ${W}x${H} xc:'#FF7E18' "$T/m1.png" -compose multiply -composite "$T/m2.png" -composite "$T/m3.png" -composite "$T/m4.png" -composite "$T/m5.png" -composite \
  -modulate 100,112,100 "$T/paper.png"
# the ink: near-black letterpress, thin in places, with flecks of paper showing through
g -size ${W}x${H} xc: -seed 31 +noise Random -blur 0x0.9 -auto-level -threshold 70% -blur 0x0.5 "$T/fleck.png"
g -size ${W}x${H} -seed 33 plasma:fractal -blur 0x12 -auto-level "$T/thin.png"
magick "$T/ink.png" \( "$T/fleck.png" -negate \) -compose multiply -composite \
  \( "$T/thin.png" -evaluate multiply 0.22 -evaluate add 76% \) -compose multiply -composite "$T/inkmask.png"
magick "$T/paper.png" \( -size ${W}x${H} xc:'#1d1a14' \) \( "$T/inkmask.png" -colorspace Gray -alpha off \) -compose over -composite "$T/printed.png"
# wear: pale scuffs, a soft vertical fold, light catching the worn edge
magick -size ${W}x${H} xc: -seed 41 +noise Random -channel G -separate +channel -alpha off -threshold 99.88% -motion-blur 0x18+24 -auto-level -blur 0x0.6 "$T/scuff.png"
magick -size ${W}x${H} xc:black -fill white -draw "rectangle 517,0 520,$H" -alpha off -colorspace Gray -blur 0x2.6 -evaluate multiply 0.2 "$T/fold-hi.png"
magick -size ${W}x${H} xc:black -fill white -draw "rectangle 522,0 532,$H" -alpha off -colorspace Gray -blur 0x9 -evaluate multiply 0.3 "$T/fold-lo.png"
magick "$T/alpha0.png" \( +clone -morphology Erode Disk:5 \) -compose minus_src -composite -alpha off -colorspace Gray -blur 0x2.5 -evaluate multiply 0.45 "$T/rim.png"
magick "$T/printed.png" \
  \( -size ${W}x${H} xc:'#f3dfc0' \) \( "$T/scuff.png" -evaluate multiply 0.55 \) -compose over -composite \
  \( -size ${W}x${H} xc:'#f6e3c6' \) \( "$T/fold-hi.png" \) -compose over -composite \
  \( -size ${W}x${H} xc:'#3a1c08' \) \( "$T/fold-lo.png" -evaluate multiply 0.5 \) -compose over -composite \
  \( -size ${W}x${H} xc:'#f4d9b4' \) \( "$T/rim.png" "$T/nib.png" -compose multiply -composite -evaluate multiply 1.6 \) -compose over -composite \
  "$T/worn.png"
# heavier wear: creases that have cracked the ink, a coffee ring and a water stain, a torn corner and a nick
mask() { local o="${@: -1}"; magick -size ${W}x${H} xc:black -fill white -stroke white "${@:1:$#-1}" -alpha off -colorspace Gray "$o"; }
CREASES=(-draw "path 'M 1188,0 Q 1262,400 1322,$H'" -draw "path 'M 0,588 Q 190,690 402,$H'")
mask -fill none -strokewidth 3 "${CREASES[@]}" -blur 0x2.4 "$T/cr-hi.png"
mask -fill none -strokewidth 12 "${CREASES[@]}" -blur 0x9 "$T/cr-lo.png"
magick "$T/cr-lo.png" -roll +11+0 "$T/cr-lo.png"                                            # the shaded side of each fold
mask -fill none -strokewidth 5 "${CREASES[@]}" -blur 0x2 "$T/cr-crack.png"
magick "$T/cr-crack.png" \( "$T/grain.png" -threshold 46% \) -compose multiply -composite -blur 0x0.6 "$T/cr-crack.png"   # broken, not a clean line
mask -fill none -strokewidth 13 -draw "ellipse 372,262 150,128 0,360" -blur 0x4 "$T/ring0.png"
magick "$T/ring0.png" \( "$T/blotch.png" -level 25%,75% \) -compose multiply -composite -evaluate multiply 0.55 "$T/ring.png"
mask -stroke none -draw "ellipse 1262,640 210,128 0,360" -blur 0x34 "$T/pool.png"
magick \( "$T/pool.png" -level 36%,46% \) \( "$T/pool.png" -level 46%,58% \) -compose minus_src -composite -blur 0x3 -evaluate multiply 0.2 "$T/poolrim.png"   # the darker tide line
magick \( "$T/pool.png" -level 30%,70% -evaluate multiply 0.13 \) "$T/poolrim.png" -compose plus -composite "$T/stain.png"
mask -stroke none -draw "polygon $W,0 $((W-178)),0 $W,152" -draw "polygon 872,$H 903,$((H-52)) 940,$H" -blur 0x7 "$T/tear0.png"
magick "$T/tear0.png" \( "$T/nib.png" -level 20%,80% -evaluate multiply 0.6 \) -compose minus_src -composite -threshold 22% -blur 0x0.8 "$T/tear.png"
magick "$T/tear.png" -morphology Dilate Disk:5 "$T/tear.png" -compose minus_src -composite -blur 0x2 \( "$T/fib1.png" -level 10%,70% \) -compose multiply -composite "$T/tearrim.png"
magick "$T/worn.png" \
  \( -size ${W}x${H} xc:'#5a3210' \) \( "$T/ring.png" -evaluate multiply 0.7 \) -compose over -composite \
  \( -size ${W}x${H} xc:'#6a4218' \) \( "$T/stain.png" \) -compose over -composite \
  \( -size ${W}x${H} xc:'#2e1606' \) \( "$T/cr-lo.png" -evaluate multiply 0.3 \) -compose over -composite \
  \( -size ${W}x${H} xc:'#f8e6c8' \) \( "$T/cr-hi.png" -evaluate multiply 0.42 \) -compose over -composite \
  \( -size ${W}x${H} xc:'#f1d7ae' \) \( "$T/cr-crack.png" "$T/ink.png" -compose multiply -composite -evaluate multiply 0.95 \) -compose over -composite \
  \( -size ${W}x${H} xc:'#f6ead6' \) \( "$T/tearrim.png" -evaluate multiply 0.95 \) -compose over -composite \
  "$T/worn.png"
magick "$T/alpha.png" \( "$T/tear.png" -negate \) -compose multiply -composite "$T/alpha.png"
magick "$T/worn.png" "$T/alpha.png" -alpha off -compose copyopacity -composite -channel RGB -sigmoidal-contrast 3x55% +channel -filter Lanczos -resize 50% -unsharp 0x0.6+0.5+0 "$OUT"
