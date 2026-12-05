#!/bin/sh
# Renders background.html into background.tiff (normal and Retina in one file) with headless Chrome.
# The window layout in DS_Store was made once with dmgbuild (https://github.com/dmgbuild/dmgbuild): Giraffe at
# 150,180 and Applications at 450,180, 112-point icons, a 600 x 400 window with no toolbar, and the background
# at /.background.tiff on a volume called Giraffe. build.sh copies both into the disk image.
set -e
cd "$(dirname "$0")"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
T="$(mktemp -d)"
for SCALE in 1 2; do
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files --user-data-dir="$T/profile" \
    --window-size=600,400 --force-device-scale-factor=$SCALE --virtual-time-budget=2000 \
    --screenshot="$T/bg-$SCALE.png" "file://$PWD/background.html" 2>/dev/null
done
tiffutil -cathidpicheck "$T/bg-1.png" "$T/bg-2.png" -out "$T/bg.tiff" >/dev/null
tiffutil -lzw "$T/bg.tiff" -out background.tiff >/dev/null
rm -rf "$T"
echo "Made Tools/dmg/background.tiff"
