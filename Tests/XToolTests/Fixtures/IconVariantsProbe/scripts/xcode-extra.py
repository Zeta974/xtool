#!/usr/bin/env python3
# Run on the Mac by xcode-reference.yml after the build. Compiles more catalogs than one app
# can hold: other combinations of icon versions and options, and flat images whose palettes
# show the order actool gives colors in.
# The workflow leaves *.car and *.png out of extra.zip, so results are renamed to *.compiled.
# Usage: xcode-extra.py <IconVariantsProbe folder> <output folder>
import json, os, random, shutil, struct, subprocess, sys, zlib

probe, out = map(os.path.abspath, sys.argv[1:3])
os.makedirs(out, exist_ok=True)
assets = os.path.join(probe, 'Probe', 'Assets.xcassets')
INFO = {"info": {"author": "xcode", "version": 1}}


def write(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        json.dump(value, f)


def actool(name, catalog, target='18.0', options=()):
    folder = os.path.join(out, name)
    os.makedirs(folder, exist_ok=True)
    command = ['xcrun', 'actool', catalog, '--compile', folder, '--output-format', 'human-readable-text',
               '--notices', '--warnings', '--target-device', 'iphone', '--target-device', 'ipad',
               '--minimum-deployment-target', target, '--platform', 'iphoneos', *options]
    result = subprocess.run(command, capture_output=True, text=True)
    with open(os.path.join(folder, 'log.txt'), 'w') as f:
        f.write(' '.join(command) + f'\nstatus {result.returncode}\n' + result.stdout + result.stderr)
    car = os.path.join(folder, 'Assets.car')
    if os.path.exists(car):
        info = subprocess.run(['xcrun', 'assetutil', '--info', car], capture_output=True, text=True).stdout
        with open(os.path.join(folder, 'info.json'), 'w') as f:
            f.write(info)
    for file in os.listdir(folder):
        if file.endswith(('.car', '.png')):
            os.rename(os.path.join(folder, file), os.path.join(folder, file + '.compiled'))


def icons(name, target='18.0', include=('AppIcon',), variants=None, options=()):
    """The probe's icon sets in `include`; `variants` maps an appearance to another file."""
    root = os.path.join(out, name + '.xcassets')
    write(os.path.join(root, 'Contents.json'), INFO)
    for icon in include:
        folder = os.path.join(root, icon + '.appiconset')
        shutil.copytree(os.path.join(assets, icon + '.appiconset'), folder)
        if variants is None:
            continue
        images = [{"filename": "any.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]
        for value, file in variants.items():
            images.append({**images[0], "filename": file,
                           "appearances": [{"appearance": "luminosity", "value": value}]})
        write(os.path.join(folder, 'Contents.json'), {"images": images, **INFO})
    actool(name, root, target, ['--app-icon', 'AppIcon', '--output-partial-info-plist',
                                os.path.join(out, name, 'partial.plist'), *options])


def flat(name, colors, width=300, height=300, target='18.0'):
    """An image that shows `colors` (RGBA) in stripes and blocks of irregular sizes."""
    pick = random.Random(name)
    rows, pixels = [], []
    while len(rows) < height:
        row = []
        while len(row) < width:
            row += [pick.choice(colors)] * pick.randint(1, 40)
        rows += [row[:width]] * pick.randint(1, 9)
    rows = rows[:height]
    for index, color in enumerate(colors):  # every color is used
        rows[index % height] = [color] + rows[index % height][1:]
    data = zlib.compress(b''.join(b'\0' + b''.join(bytes(c) for c in row) for row in rows))

    def chunk(kind, body):
        return struct.pack('>I', len(body)) + kind + body + struct.pack('>I', zlib.crc32(kind + body))

    root = os.path.join(out, name + '.xcassets')
    write(os.path.join(root, 'Contents.json'), INFO)
    write(os.path.join(root, 'Flat.imageset', 'Contents.json'),
          {"images": [{"filename": "flat.png", "idiom": "universal"}], **INFO})
    with open(os.path.join(root, 'Flat.imageset', 'flat.png'), 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 6, 0, 0, 0))
                + chunk(b'sRGB', b'\0') + chunk(b'IDAT', data) + chunk(b'IEND', b''))
    actool(name, root, target)


icons('dark-only', variants={'dark': 'dark.png'})
icons('tinted-only', variants={'tinted': 'tinted.png'})
icons('opaque-dark', variants={'dark': 'any.png'})
icons('color-tinted', variants={'tinted': 'any.png'})
icons('clear-tinted', variants={'tinted': 'dark.png'})
for target in ('15.0', '17.0', '26.0'):
    icons('target-' + target, target)
both = ('AppIcon', 'IconStar', 'IconPlain')
icons('alternates', include=both, options=['--alternate-app-icon', 'IconStar', '--alternate-app-icon', 'IconPlain'])
icons('alternate-plain', include=both, options=['--alternate-app-icon', 'IconPlain'])
icons('alternate-missing', include=both, options=['--alternate-app-icon', 'Nothing'])
icons('all', include=both, options=['--include-all-app-icons'])
icons('unused', include=both)
icons('standalone-none', include=both, options=['--alternate-app-icon', 'IconPlain', '--standalone-icon-behavior', 'none'])
icons('standalone-all', include=both, options=['--alternate-app-icon', 'IconPlain', '--standalone-icon-behavior', 'all'])

shuffle = random.Random(1)
for count in (2, 3, 5, 8, 16, 40, 100, 200, 256, 257):
    flat(f'palette-{count}', [tuple(shuffle.randrange(256) for _ in range(3)) + (255,) for _ in range(count)])
for channel, letter in enumerate('rgb'):
    flat(f'ramp-{letter}', [tuple(v if i == channel else 0 for i in range(3)) + (255,) for v in range(0, 256, 5)])
flat('ramp-gray-red', [(v, v, 255 - v, 255) for v in range(0, 256, 3)])
flat('palette-clear', [(0, 0, 0, 0), (255, 0, 0, 255), (0, 0, 255, 255), (0, 153, 0, 255)])
flat('palette-large', [(200, 30, 30, 255), (30, 200, 30, 255), (30, 30, 200, 255), (250, 240, 10, 255)], 2600, 1800)
for target in ('12.0', '13.0', '15.0'):
    flat('flat-' + target, [(200, 30, 30, 255), (30, 200, 30, 255), (30, 30, 200, 255)], target=target)
