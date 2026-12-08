#!/bin/sh
# Remakes what build.sh copies into the disk image:
#   background.tiff   background.html rendered with headless Chrome (normal and Retina in one file)
#   DS_Store          Finder's window layout, made with dmgbuild (https://github.com/dmgbuild/dmgbuild): Giraffe at
#                     150,180 and Applications at 450,180, 112-point icons, a 600 x 400 window with no toolbar, and the
#                     background at /.background.tiff on a volume called Giraffe
#   VolumeIcon.icns   make-volume-icon.py
# Needs Google Chrome and a Python with dmgbuild and Pillow: PYTHON=/path/to/venv/bin/python Tools/dmg/make.sh
set -e
cd "$(dirname "$0")"
PYTHON="${PYTHON:-python3}"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
T="$(mktemp -d)"
for SCALE in 1 2; do
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files --user-data-dir="$T/profile" \
    --window-size=600,400 --force-device-scale-factor=$SCALE --virtual-time-budget=2000 \
    --screenshot="$T/bg-$SCALE.png" "file://$PWD/background.html" 2>/dev/null
done
tiffutil -cathidpicheck "$T/bg-1.png" "$T/bg-2.png" -out "$T/bg.tiff" >/dev/null
tiffutil -lzw "$T/bg.tiff" -out background.tiff >/dev/null
echo "Made Tools/dmg/background.tiff"

# dmgbuild makes a whole disk image; only its .DS_Store is kept. Any app called Giraffe.app will do for the layout.
mkdir -p "$T/Giraffe.app"
cat > "$T/settings.py" <<PY
files = ["$T/Giraffe.app"]
symlinks = {"Applications": "/Applications"}
background = "$PWD/background.tiff"
window_rect = ((200, 120), (600, 400))
icon_size = 112
text_size = 13
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_locations = {"Giraffe.app": (150, 180), "Applications": (450, 180)}
PY
"$PYTHON" -m dmgbuild -s "$T/settings.py" Giraffe "$T/layout.dmg" >/dev/null
MOUNT="$(hdiutil attach -nobrowse -noautoopen -readonly "$T/layout.dmg" | awk -F'\t' '/\/Volumes\//{print $NF}')"
cp "$MOUNT/.DS_Store" DS_Store
hdiutil detach -quiet "$MOUNT"
echo "Made Tools/dmg/DS_Store"

"$PYTHON" make-volume-icon.py
rm -rf "$T"
