#!/usr/bin/env python3
# Draws the icons and writes Probe/Assets.xcassets. Usage: make-assets.py
import json, os, shutil, struct, zlib

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'Probe', 'Assets.xcassets')
INFO = {"info": {"author": "xcode", "version": 1}}
SIZE = 1024
SHAPES = {
    'circle': lambda x, y: x * x + y * y < 300 ** 2,
    'square': lambda x, y: max(abs(x), abs(y)) < 260,
    'cross': lambda x, y: min(abs(x), abs(y)) < 90 and max(abs(x), abs(y)) < 320,
}


def png(path, channels, pixel):
    """An 8-bit PNG; `pixel` returns the channels: 1 gray, 3 RGB, 4 RGBA."""
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)
        for x in range(SIZE):
            rows += bytes(pixel(x, y))

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))

    header = struct.pack('>IIBBBBB', SIZE, SIZE, 8, {1: 0, 3: 2, 4: 6}[channels], 0, 0, 0)
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'sRGB', b'\0')
                + chunk(b'IDAT', zlib.compress(bytes(rows), 9)) + chunk(b'IEND', b''))


def icon(name, shape, color, variants):
    folder = os.path.join(ROOT, name + '.appiconset')
    os.makedirs(folder)
    inside = lambda x, y: SHAPES[shape](x - SIZE // 2, y - SIZE // 2)
    # Any appearance: a white shape on a gradient, opaque.
    png(os.path.join(folder, 'any.png'), 3, lambda x, y: (255, 255, 255) if inside(x, y)
        else tuple(c * (1536 - y) // 1536 for c in color))
    images = [{"filename": "any.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]
    if 'dark' in variants:
        # The way Apple asks for it: the shape on a transparent background.
        png(os.path.join(folder, 'dark.png'), 4, lambda x, y: (*color, 255) if inside(x, y) else (0, 0, 0, 0))
    if 'tinted' in variants:
        png(os.path.join(folder, 'tinted.png'), 1, lambda x, y: (255 - y // 8,) if inside(x, y) else (0,))
    for value in variants:
        images.append({"appearances": [{"appearance": "luminosity", "value": value}], "filename": value + '.png',
                       "idiom": "universal", "platform": "ios", "size": "1024x1024"})
    write(os.path.join(folder, 'Contents.json'), {"images": images, **INFO})


def write(path, value):
    with open(path, 'w') as f:
        json.dump(value, f, indent=2)
        f.write('\n')


shutil.rmtree(ROOT, ignore_errors=True)
os.makedirs(ROOT)
write(os.path.join(ROOT, 'Contents.json'), INFO)
icon('AppIcon', 'circle', (30, 110, 240), ['dark', 'tinted'])
icon('IconStar', 'square', (240, 120, 20), ['dark', 'tinted'])
icon('IconPlain', 'cross', (40, 170, 80), [])
