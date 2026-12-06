# Generates assets/AppIcon-1024.png (the app icon). Run: uv run --with pillow python3 assets/make_icon.py assets/AppIcon-1024.png
import math, sys
from PIL import Image, ImageDraw

S = 4  # supersample
N = 1024 * S
out = sys.argv[1] if len(sys.argv) > 1 else "AppIcon-1024.png"

img = Image.new("RGBA", (N, N), (0, 0, 0, 0))

# Body: macOS-style rounded square, 824pt inside a 1024 canvas
x0, y0, x1, y1 = 100 * S, 100 * S, 924 * S, 924 * S
grad = Image.new("RGBA", (N, N))
gd = ImageDraw.Draw(grad)
top, bot = (58, 58, 62), (18, 18, 20)
for y in range(N):
    t = min(max((y - y0) / (y1 - y0), 0), 1)
    c = tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3))
    gd.line([(0, y), (N, y)], fill=c + (255,))
mask = Image.new("L", (N, N), 0)
ImageDraw.Draw(mask).rounded_rectangle([x0, y0, x1, y1], radius=185 * S, fill=255)
img.paste(grad, (0, 0), mask)

# White counter-clockwise "restore" arrow
d = ImageDraw.Draw(img)
cx = cy = 512 * S
r = 235 * S
w = 54 * S
white = (255, 255, 255, 255)
d.arc([cx - r, cy - r, cx + r, cy + r], start=180, end=485, fill=white, width=w)
# round cap at the tail (lower-left)
ta = math.radians(125)
rm = r - w / 2
tx, ty = cx + rm * math.cos(ta), cy + rm * math.sin(ta)
d.ellipse([tx - w / 2, ty - w / 2, tx + w / 2, ty + w / 2], fill=white)
# arrowhead at the left, pointing down (counter-clockwise motion)
hx = cx - rm
half = 92 * S
d.polygon([(hx - half, cy - 10 * S), (hx + half, cy - 10 * S), (hx, cy + 105 * S)], fill=white)

img = img.resize((1024, 1024), Image.LANCZOS)
img.save(out)
