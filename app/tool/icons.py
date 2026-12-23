"""Draws the Paceon mark into every launcher icon size. Run from app/: python tool/icons.py"""
import json, math
from pathlib import Path
from PIL import Image, ImageDraw

VOLT, INK = (200, 240, 49, 255), (14, 17, 16, 255)

def mark(size, scale, background):
    k = 4; n = size * k; s = n / 100 * scale
    im = Image.new('RGBA', (n, n), background or (0, 0, 0, 0)); d = ImageDraw.Draw(im)
    ox, oy = n / 2 - 54 * s, n / 2 - 51 * s
    pts = [(30, 88 - i * 0.25) for i in range(201)]
    pts += [(54 + 24 * math.cos(math.pi + math.pi * 1.54 * i / 600), 38 + 24 * math.sin(math.pi + math.pi * 1.68 * i / 600)) for i in range(601)]
    r = 7.5 * s
    for x, y in pts:
        x, y = ox + x * s, oy + y * s; d.ellipse((x - r, y - r, x + r, y + r), fill=VOLT)
    return im.resize((size, size), Image.LANCZOS)

res = Path('android/app/src/main/res')
for name, px in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
    mark(px, 0.68, INK).save(res / f'mipmap-{name}/ic_launcher.png', optimize=True)
assets = Path('ios/Runner/Assets.xcassets')
for i in json.loads((assets / 'AppIcon.appiconset/Contents.json').read_text())['images']:
    px = round(float(i['size'].split('x')[0]) * int(i['scale'][0]))
    mark(px, 0.68, INK).convert('RGB').save(assets / 'AppIcon.appiconset' / i['filename'], optimize=True)
for suffix, px in (('', 120), ('@2x', 240), ('@3x', 360)):
    mark(px, 0.95, None).save(assets / f'LaunchImage.imageset/LaunchImage{suffix}.png', optimize=True)
Path('assets/brand').mkdir(exist_ok=True); mark(1024, 0.68, INK).convert('RGB').save('assets/brand/icon-1024.png', optimize=True)
