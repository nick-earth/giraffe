"""Makes Tools/dmg/VolumeIcon.icns: the icon macOS gives every mounted disk image (the silver drive with an arrow,
Removable.icns), with its arrow swapped for the whole giraffe in Giraffe's amber. Run it again only if the icon should change:

    python3 Tools/dmg/make-volume-icon.py      (needs Pillow: pip install pillow)

Each size inside Apple's .icns is edited on its own, so the small sizes keep Apple's own drawing instead of being
shrunk from the big one. It reads the drive from the Mac it runs on, so the result matches that macOS (made on 27).
"""
import os, subprocess, tempfile
from PIL import Image, ImageChops, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
DRIVE = "/System/Library/Extensions/IOStorageFamily.kext/Contents/Resources/Removable.icns"
AMBER = (232, 150, 20)      # Giraffe's amber, a touch deeper than the app icon so it reads on silver
T = tempfile.mkdtemp()

def run(*args): subprocess.run(args, check=True, stdout=subprocess.DEVNULL)

run("iconutil", "-c", "iconset", DRIVE, "-o", f"{T}/drive.iconset")
run("swiftc", "-swift-version", "5", f"{ROOT}/Tools/make-icon.swift", "-o", f"{T}/make-icon")
run(f"{T}/make-icon", "giraffe", f"{T}/giraffe.png")

# The whole giraffe as one shape (spots and eye cut out), 1024 scale: centred on the drive and rising out of its
# base, the neck's straight cut resting on the base's top edge.
glyph = Image.open(f"{T}/giraffe.png").getchannel("A")
glyph = glyph.crop(glyph.getbbox())
H = 600
glyph = glyph.resize((round(glyph.width * H / glyph.height), H), Image.LANCZOS)
GX, GY = 512 - glyph.width // 2, 238
ARROW = (340, 262, 686, 656)   # the arrow and its sunken edge, with a margin, at 1024

def edit(img):
    s = img.width / 1024
    px = img.load()
    # 1. Paint out the arrow: each row inside the box becomes a straight blend of the drive's face either side of
    #    it. The face is a smooth gradient there, so nothing shows where the arrow was.
    x0, y0, x1, y1 = (round(v * s) for v in ARROW)
    for y in range(y0, y1):
        a, c = px[x0, y], px[x1, y]
        for x in range(x0 + 1, x1):
            k = (x - x0) / (x1 - x0)
            px[x, y] = tuple(round(a[i] + (c[i] - a[i]) * k) for i in range(4))
    # 2. The giraffe, sunk into the face the way Apple's arrow is: a flat amber shape with a soft shadow along its
    #    top edges (the shape, nudged down and blurred, cut away from itself).
    size = (max(1, round(glyph.width * s)), max(1, round(glyph.height * s)))
    m = glyph.resize(size, Image.LANCZOS)
    pad = max(2, round(8 * s))
    big = Image.new("L", (size[0] + 2 * pad, size[1] + 2 * pad))
    big.paste(m, (pad, pad))
    shifted = Image.new("L", big.size)
    shifted.paste(big, (0, max(1, round(5 * s))))
    shade = ImageChops.subtract(big, shifted.filter(ImageFilter.GaussianBlur(max(0.6, 4 * s))))
    shade = shade.point(lambda v: v * 0.45)
    at = (round(GX * s) - pad, round(GY * s) - pad)
    img.paste(Image.new("RGBA", big.size, AMBER + (255,)), at, big)
    img.paste(Image.new("RGBA", big.size, (120, 70, 0, 255)), at, shade)
    return img

os.makedirs(f"{T}/Volume.iconset")
for name in sorted(os.listdir(f"{T}/drive.iconset")):
    img = edit(Image.open(f"{T}/drive.iconset/{name}").convert("RGBA"))
    img.save(f"{T}/Volume.iconset/{name}")
    if name == "icon_512x512@2x.png": img.save(f"{T}/preview.png")
run("iconutil", "-c", "icns", f"{T}/Volume.iconset", "-o", f"{HERE}/VolumeIcon.icns")
print(f"Made Tools/dmg/VolumeIcon.icns (preview: {T}/preview.png, every size in {T}/Volume.iconset)")
