#!/usr/bin/env python3
# Run on the Mac by xcode-reference.yml after the build. Compiles catalogs that show:
#   names-*  the ID number actool gives each asset name, also when two names get the same one
#   key-*    the attributes listed in the key format for one feature at a time, and combined
#   atlas-*  how small images are packed together
#   large-*  how images over 4 MB are cut
#   ties-*   the order of palette colors whose bytes have the same xor
#   again-*  whether actool gives the same file twice
# The workflow leaves *.car and *.png out of extra.zip, so results are renamed to *.compiled.
# Usage: xcode-extra.py <CatalogKeysProbe folder> <output folder>
import concurrent.futures, itertools, json, os, random, string, struct, subprocess, sys, zlib

out = os.path.abspath(sys.argv[2])
os.makedirs(out, exist_ok=True)
INFO = {"info": {"author": "xcode", "version": 1}}
jobs = []


def write(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        json.dump(value, f)


def png(path, width, height, pixel, channels=4):
    """`pixel(x, y)` gives a tuple of 8-bit samples."""
    def chunk(kind, body):
        return struct.pack('>I', len(body)) + kind + body + struct.pack('>I', zlib.crc32(kind + body))

    rows = b''.join(b'\0' + b''.join(bytes(pixel(x, y)) for x in range(width)) for y in range(height))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n'
                + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, {1: 0, 2: 4, 3: 2, 4: 6}[channels], 0, 0, 0))
                + chunk(b'sRGB', b'\0') + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))


def actool(name, target, devices, options):
    folder = os.path.join(out, name)
    os.makedirs(folder, exist_ok=True)
    command = ['xcrun', 'actool', os.path.join(out, name + '.xcassets'), '--compile', folder,
               '--output-format', 'human-readable-text', '--notices', '--warnings',
               *itertools.chain(*(['--target-device', d] for d in devices)),
               '--minimum-deployment-target', target, '--platform', 'iphoneos',
               *[o.replace('OUT', folder) for o in options]]
    result = subprocess.run(command, capture_output=True, text=True)
    with open(os.path.join(folder, 'log.txt'), 'w') as f:
        f.write(' '.join(command) + f'\nstatus {result.returncode}\n' + result.stdout + result.stderr)
    for file in os.listdir(folder):
        if file.endswith(('.car', '.png')):
            os.rename(os.path.join(folder, file), os.path.join(folder, file + '.compiled'))


def catalog(name, assets, target='18.0', devices=('iphone', 'ipad'), options=()):
    """`assets` maps a path such as `Name.colorset` to its Contents.json; writes the catalog."""
    root = os.path.join(out, name + '.xcassets')
    write(os.path.join(root, 'Contents.json'), INFO)
    for path, contents in assets.items():
        write(os.path.join(root, path, 'Contents.json'), {**contents, **INFO})
        for index, image in enumerate(contents.get('images', [])):
            size = image.pop('_size', None)
            if size:
                shade = 40 + 23 * index % 200
                png(os.path.join(root, path, image['filename']), *size,
                    lambda x, y: (shade, x * 255 // size[0], y * 255 // size[1], 255))
                write(os.path.join(root, path, 'Contents.json'), {**contents, **INFO})
        if 'data' in contents:
            with open(os.path.join(root, path, 'data.bin'), 'wb') as f:
                f.write(b'some data')
    jobs.append((name, target, devices, options))


def color(**keys):
    return {"idiom": "universal", **keys, "color": {"color-space": "srgb", "components": {
        "red": "0.2", "green": "0.4", "blue": "0.8", "alpha": "1.0"}}}


def image(index, pixels, **keys):
    return {"idiom": "universal", **keys, "filename": f"image{index}.png", "_size": pixels}


def images(*variants, pixels=(200, 200)):
    return {"images": [image(i, pixels, **v) for i, v in enumerate(variants)]}


# Names
PLAIN = {"colors": [color()]}
chars = string.ascii_letters + string.digits
names = [f'{c}' for c in string.ascii_lowercase + string.digits]
names += [f'x{c}' for c in chars if c not in 'x'] + [f'{c}x' for c in string.ascii_lowercase + string.digits if c != 'x']
names += [f'x{c}yz' for c in string.ascii_lowercase] + [f'{c}xyz' for c in string.ascii_lowercase]
names += ['x' + chr(c) for c in range(33, 127) if not chr(c).isalnum() and chr(c) not in '/:.'] + ['x y', 'x é', 'xé', 'xè', 'x日', 'x🙂']
names += ['q' * n for n in range(2, 41)] + ['q' * 64, 'q' * 95, 'q' * 96, 'q' * 97, 'q' * 130]
folded, unique = set(), []
for n in names:  # the Mac's file system ignores case
    if n.lower() not in folded:
        folded.add(n.lower())
        unique.append(n)
catalog('names-chosen', {n + '.colorset': PLAIN for n in unique})
catalog('names-upper', {c + '.colorset': PLAIN for c in string.ascii_uppercase})
pick = random.Random(7)
many = sorted({''.join(pick.choice(string.ascii_lowercase) for _ in range(pick.randint(3, 9))) for _ in range(3000)})
catalog('names-many', {n + '.colorset': PLAIN for n in many})
catalog('names-many-images', {n + '.imageset': images({}, pixels=(8, 8)) for n in many[:1200]})
catalog('names-kinds', {'Color/Same.colorset': PLAIN, 'Image/Same.imageset': images({}),
                        'Data/Same.dataset': {"data": [{"idiom": "universal", "filename": "data.bin"}]}})
catalog('names-folders', {'Group/Same.colorset': PLAIN, 'Group': {"properties": {"provides-namespace": True}}})

# Key format
light = lambda *values: {"appearances": [{"appearance": a, "value": v} for a, v in values]}
DARK, CONTRAST = light(('luminosity', 'dark')), light(('contrast', 'high'))
scales = [{"scale": s} for s in ('1x', '2x', '3x')]
kinds = {
    'color': {'C.colorset': PLAIN},
    'color-dark': {'C.colorset': {"colors": [color(), color(**DARK)]}},
    'color-contrast': {'C.colorset': {"colors": [color(), color(**CONTRAST)]}},
    'color-gamut': {'C.colorset': {"colors": [color(**{"display-gamut": g}) for g in ('sRGB', 'display-P3')]}},
    'color-idiom': {'C.colorset': {"colors": [color(), color(idiom='ipad')]}},
    'color-locale': {'C.colorset': {"colors": [color(), color(locale='fr')], "properties": {"localizable": True}}},
    'image': {'I.imageset': images(*scales)},
    'image-single': {'I.imageset': images({})},
    'image-dark': {'I.imageset': images({}, DARK)},
    'image-gamut': {'I.imageset': images({"display-gamut": "sRGB"}, {"display-gamut": "display-P3"})},
    'image-idiom': {'I.imageset': images({"idiom": "iphone"}, {"idiom": "ipad"})},
    'image-locale': {'I.imageset': {**images({}, {"locale": "fr"}), "properties": {"localizable": True}}},
    'image-locales': {'I.imageset': {**images({}, {"locale": "fr"}, {"locale": "de"}, {"locale": "zh-Hans"}),
                                     "properties": {"localizable": True}}},
    'image-width': {'I.imageset': images({}, {"width-class": "compact"}, {"width-class": "regular"})},
    'image-height': {'I.imageset': images({}, {"height-class": "compact"}, {"height-class": "regular"})},
    'image-memory': {'I.imageset': images({}, {"memory": "1GB"}, {"memory": "4GB"}, {"memory": "6GB"})},
    'image-graphics': {'I.imageset': images({}, {"graphics-feature-set": "metal3v1"},
                                            {"graphics-feature-set": "apple5"})},
    'image-direction': {'I.imageset': images({"language-direction": "left-to-right"},
                                             {"language-direction": "right-to-left"})},
    'image-mirrored': {'I.imageset': images({"language-direction": "left-to-right"})},
    'image-subtype': {'I.imageset': images({"idiom": "iphone", "scale": "2x"},
                                           {"idiom": "iphone", "scale": "2x", "subtype": "retina4"})},
    'image-slices': {'I.imageset': images({"resizing": {"mode": "3-part-horizontal",
                     "center": {"mode": "stretch", "width": 1}, "cap-insets": {"left": 9, "right": 9}}})},
    'image-small': {'I.imageset': images(*scales, pixels=(20, 20))},
    'image-lossy': {'I.imageset': {**images({}), "properties": {"compression-type": "lossy"}}},
    'data': {'D.dataset': {"data": [{"idiom": "universal", "filename": "data.bin"}]}},
}
for name, assets in kinds.items():
    catalog('key-' + name, assets)
everything = {}
for name, assets in kinds.items():
    for path, contents in assets.items():
        everything[name.title().replace('-', '') + '.' + path.split('.')[1]] = json.loads(json.dumps(contents))
for contents in everything.values():
    for index, entry in enumerate(contents.get('images', [])):
        entry['_size'] = (200, 200)
catalog('key-everything', everything)
for target in ('12.0', '13.0', '14.0', '15.0', '16.0', '17.0', '26.0'):
    catalog('key-image-' + target, {'I.imageset': images(*scales)}, target)
    catalog('key-dark-' + target, {'C.colorset': {"colors": [color(), color(**DARK)]}}, target)
catalog('key-iphone', {'I.imageset': images({"idiom": "iphone"}, {"idiom": "ipad"})}, devices=['iphone'])
ICON = ['--app-icon', 'AppIcon', '--output-partial-info-plist', 'OUT/partial.plist']
one = {'AppIcon.appiconset': images({"platform": "ios", "size": "1024x1024"}, pixels=(1024, 1024))}
catalog('key-icon', one, options=ICON)
SIZES = [("iphone", 20, (2, 3)), ("iphone", 29, (2, 3)), ("iphone", 40, (2, 3)), ("iphone", 60, (2, 3)),
         ("ipad", 20, (1, 2)), ("ipad", 29, (1, 2)), ("ipad", 40, (1, 2)), ("ipad", 76, (1, 2)),
         ("ipad", 83.5, (2,)), ("ios-marketing", 1024, (1,))]


def sized(keep=lambda idiom, size, scale: True):
    entries = [(i, s, k) for i, s, ks in SIZES for k in ks if keep(i, s, k)]
    return {'AppIcon.appiconset': {"images": [
        image(n, (round(s * k),) * 2, idiom=i, size=f'{s}x{s}', scale=f'{k}x') for n, (i, s, k) in enumerate(entries)]}}


catalog('key-sized', sized(), options=ICON)
catalog('key-sized-iphone', sized(), devices=['iphone'], options=ICON)
catalog('key-sized-some', sized(lambda i, s, k: s in (60, 1024)), options=ICON)
catalog('key-sized-15.0', sized(), '15.0', options=ICON)
catalog('key-icon-dark-color', {**one, 'C.colorset': {"colors": [color(), color(**DARK)]}}, options=ICON)

# Atlases
catalog('atlas-one', {'A.imageset': images({}, pixels=(20, 20))})
catalog('atlas-two', {'A.imageset': images({}, pixels=(20, 20)), 'B.imageset': images({}, pixels=(20, 20))})
catalog('atlas-sizes', {f'S{n}.imageset': images({}, pixels=(n, n)) for n in range(4, 200, 7)})
catalog('atlas-shapes', {f'S{n}.imageset': images({}, pixels=(pick.randint(5, 90), pick.randint(5, 90))) for n in range(40)})
catalog('atlas-scales', {f'S{n}.imageset': images(*scales, pixels=(10 + 3 * n, 30 - n)) for n in range(8)})
catalog('atlas-dark', {f'S{n}.imageset': images({}, DARK, pixels=(24, 24)) for n in range(3)})
for edge in (64, 96, 100, 113, 128, 129, 160, 180):
    catalog(f'atlas-edge-{edge}', {'A.imageset': images({}, pixels=(edge, edge)), 'B.imageset': images({}, pixels=(edge, 30))})

# Images over 4 MB. 1024x1024 is 4 MB exactly.
wave = lambda x, y: ((x * 3 + y) & 255, (x + (y >> 2)) & 255, (x * y >> 7) & 255, 255)
for name, width, height in (('exact', 1024, 1024), ('over', 1024, 1025), ('wide', 2100, 700), ('tall', 700, 2100)):
    root = os.path.join(out, 'large-' + name + '.xcassets')
    png(os.path.join(root, 'L.imageset', 'l.png'), width, height, wave)
    catalog('large-' + name, {'L.imageset': {"images": [{"idiom": "universal", "filename": "l.png"}]}})
for name, channels, pixel in (('gray', 1, lambda x, y: ((x + y) & 255,)),
                              ('alpha', 4, lambda x, y: (*wave(x, y)[:3], y & 255))):
    root = os.path.join(out, 'large-' + name + '.xcassets')
    png(os.path.join(root, 'L.imageset', 'l.png'), 1500, 1200, pixel, channels)
    catalog('large-' + name, {'L.imageset': {"images": [{"idiom": "universal", "filename": "l.png"}]}})

# Palettes: blue is red xor green, so every color has the same hash
for count in (3, 6, 12, 20, 32, 64, 128, 250):
    colors = [(r, g, r ^ g, 255) for r, g in pick.sample([(r, g) for r in range(256) for g in range(256)], count)]
    root = os.path.join(out, f'ties-{count}.xcassets')
    png(os.path.join(root, 'T.imageset', 't.png'), 256, 256, lambda x, y: colors[(x // 5 + y // 3 * 7) % count])
    catalog(f'ties-{count}', {'T.imageset': {"images": [{"idiom": "universal", "filename": "t.png"}]}})

for number in (1, 2):
    catalog(f'again-{number}', {f'Asset{n}.colorset': PLAIN for n in range(60)})

with concurrent.futures.ThreadPoolExecutor(3) as pool:
    list(pool.map(lambda job: actool(*job), jobs))
