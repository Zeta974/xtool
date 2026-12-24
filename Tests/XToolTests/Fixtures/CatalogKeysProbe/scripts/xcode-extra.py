#!/usr/bin/env python3
# Run on the Mac by xcode-reference.yml after the build. Compiles catalogs that show:
#   names-*  the ID number actool gives each asset name, also when two names get the same one
#   key-*    the attributes listed in the key format for one feature at a time, and combined
#   atlas-*  how small images are packed together
#   large-*  how images over 4 MB are cut
#   ties-*   the order of palette colors whose bytes have the same xor
#   again-*  whether actool gives the same file twice
#   group-*  how images are divided over several atlases
#   mixed-*  which images share an atlas
#   icon-*   app icon sets with one image per size: devices, targets, missing or odd images
#   value-*  the numbers of more key values, and the compression types
# The workflow leaves *.car and *.png out of extra.zip, so results are renamed to *.compiled.
# Usage: xcode-extra.py <CatalogKeysProbe folder> <output folder>
import concurrent.futures, itertools, json, math, os, random, string, struct, subprocess, sys, zlib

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
single = lambda: {'AppIcon.appiconset': images({"platform": "ios", "size": "1024x1024"}, pixels=(1024, 1024))}
catalog('key-icon', single(), options=ICON)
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
catalog('key-icon-dark-color', {**single(), 'C.colorset': {"colors": [color(), color(**DARK)]}}, options=ICON)


def icons(*slots, **keys):
    """An icon set with one (idiom, points, scale, pixels) image per slot; no pixels for an empty one."""
    entries = []
    for n, (idiom, size, scale, *pixels) in enumerate(slots):
        entry = image(n, (pixels or [round(size * scale)]) * 2, idiom=idiom, size=f'{size}x{size}', scale=f'{scale}x')
        if pixels == [None]:
            del entry['filename'], entry['_size']
        entries.append(entry)
    return {'AppIcon.appiconset': {"images": entries, **keys}}


def painted(name, assets, channels, pixel, **options):
    """Like `catalog`, with every image painted by `pixel` instead."""
    for path, contents in assets.items():
        for entry in contents['images']:
            width, height = entry.pop('_size')
            png(os.path.join(out, name + '.xcassets', path, entry['filename']), width, height, pixel, channels)
    catalog(name, assets, **options)


STORE = ('ios-marketing', 1024, 1)
PHONE = [('iphone', 20, 2), ('iphone', 60, 2), ('iphone', 60, 3)]
PAD = [('ipad', 20, 1), ('ipad', 76, 2), ('ipad', 83.5, 2)]
for target in ('12.0', '13.0', '17.0'):
    catalog(f'icon-target-{target}', sized(), target, options=ICON)
for name, contents in (('sized', sized), ('single', single)):
    catalog(f'icon-compress-{name}', contents(), options=[*ICON, '--compress-pngs'])
    for behavior in ('all', 'none'):
        catalog(f'icon-loose-{behavior}-{name}', contents(), options=[*ICON, '--standalone-icon-behavior', behavior])
catalog('icon-phone-only', icons(*PHONE, STORE), devices=['iphone'], options=ICON)
catalog('icon-pad-only', icons(*PAD, STORE), devices=['ipad'], options=ICON)
catalog('icon-pad-without-60', icons(*PAD, STORE), options=ICON)
catalog('icon-without-store', icons(*PHONE, *PAD), options=ICON)
catalog('icon-old-sizes', icons(('iphone', 29, 1), ('iphone', 57, 1), ('iphone', 57, 2), ('ipad', 50, 1), ('ipad', 50, 2),
                                ('ipad', 72, 1), ('ipad', 72, 2), *PHONE, *PAD, STORE), options=ICON)
catalog('icon-wrong-pixels', icons(('iphone', 60, 2, 100), ('iphone', 60, 3), STORE), options=ICON)
catalog('icon-empty-slots', icons(('iphone', 20, 2, None), ('iphone', 40, 3, None), *PHONE[1:], STORE), options=ICON)
catalog('icon-all-empty', icons(*((*slot, None) for slot in PHONE)), options=ICON)
catalog('icon-single-empty', {'AppIcon.appiconset': {"images": [
    {"idiom": "universal", "platform": "ios", "size": "1024x1024"}]}}, options=ICON)
catalog('icon-twice', icons(('iphone', 60, 2), ('iphone', 60, 2), STORE), options=ICON)
both = icons(*PHONE)
both['AppIcon.appiconset']['images'].append(
    image(9, (1024, 1024), platform='ios', size='1024x1024'))
catalog('icon-single-and-sized', both, options=ICON)
catalog('icon-alternates', {**sized(), 'Other.appiconset': icons(*PHONE, *PAD, STORE)['AppIcon.appiconset']},
        options=[*ICON, '--include-all-app-icons'])
catalog('icon-with-images', {**sized(), **{f'S{n}.imageset': images(
    {"idiom": "iphone", "scale": "2x"}, {"idiom": "ipad", "scale": "2x"}, pixels=(30 + n, 30)) for n in range(3)}}, options=ICON)
painted('icon-gray', icons(*PHONE, *PAD, STORE), 1, lambda x, y: ((x * 5 + y) & 255,), options=ICON)
painted('icon-alpha', icons(*PHONE, *PAD, STORE), 4, lambda x, y: (x & 255, y & 255, 40, 128), options=ICON)

# Small icons that are alone at their scale, so not in an atlas: how each size is stored, and
# how runs of the same pixel are (each letter is a color; rows 10 to 19 are rows 0 to 9 again).
for size in (29, 40, 50, 57, 72):
    catalog(f'icon-alone-{size}', icons(('ipad', size, 1), STORE), options=ICON)
RUNS = ['A' * 20, 'A' * 20, 'AB' * 10, 'AABB' * 5, 'AAABBBCCCDDDAAABBBCD', 'AAAABBBBCCCCDDDDAAAA', 'ABCD' + 'A' * 16,
        'A' * 16 + 'ABCD', 'AB' + 'C' * 15 + 'ABC', 'ABCDDDDDDDDDDDDDDCBA']
for kind, channels, colors in (('opaque', 3, dict(A=(200, 10, 30), B=(5, 90, 250), C=(0, 0, 0), D=(255, 255, 255))),
                               ('alpha', 4, dict(A=(200, 10, 30, 255), B=(5, 90, 250, 128), C=(0, 0, 0, 0), D=(9, 9, 9, 40))),
                               ('gray', 1, dict(A=(200,), B=(90,), C=(0,), D=(255,)))):
    painted('icon-runs-' + kind, icons(('ipad', 20, 1), ('iphone', 60, 2), STORE), channels,
            lambda x, y: colors[RUNS[y % 10][x % 20]], options=ICON)
painted('icon-small-gray', icons(('ipad', 20, 1), ('ipad', 29, 1), ('ipad', 40, 1), STORE), 1,
        lambda x, y: ((x * 5 + y) & 255,), options=ICON)
painted('icon-compress-gray', icons(*PHONE, *PAD, STORE), 1, lambda x, y: ((x * 5 + y) & 255,), options=[*ICON, '--compress-pngs'])
painted('icon-compress-alpha', icons(*PHONE, *PAD, STORE), 4, lambda x, y: (x & 255, y & 255, 40, 128),
        options=[*ICON, '--compress-pngs'])

# "All Sizes" of an iOS icon in Xcode 14 and later: one idiom for every device
LUMINOSITY = [{"appearances": [{"appearance": "luminosity", "value": value}]} for value in ('dark', 'tinted')]


def universal(*looks):
    sizes = [(size, scale) for size in (20, 29, 38, 40, 60) for scale in (2, 3)]
    sizes += [(64, 2), (64, 3), (68, 2), (76, 2), (83.5, 2), (1024, None)]
    return {'AppIcon.appiconset': {"images": [
        image(n, [round(size * (scale or 1))] * 2, platform='ios', size=f'{size}x{size}', **look,
              **({"scale": f'{scale}x'} if scale else {}))
        for n, (size, scale, look) in enumerate((*slot, look) for look in ({}, *looks) for slot in sizes)]}}


catalog('icon-universal', universal(), options=ICON)
catalog('icon-universal-phone-only', universal(), devices=['iphone'], options=ICON)
catalog('icon-universal-loose-all', universal(), options=[*ICON, '--standalone-icon-behavior', 'all'])
catalog('icon-universal-looks', universal(*LUMINOSITY), options=[*ICON, '--compress-pngs'])

# What decides if the 1024 image is written next to the car
looks = lambda *keys: {'AppIcon.appiconset': images(*({"platform": "ios", "size": "1024x1024", **look} for look in ({}, *keys)),
                                                    pixels=(1024, 1024))}
ALL = [*ICON, '--standalone-icon-behavior', 'all']
catalog('icon-loose-all-dark', looks(LUMINOSITY[0]), options=ALL)
catalog('icon-loose-all-tinted', looks(LUMINOSITY[1]), options=ALL)
catalog('icon-loose-all-looks', looks(*LUMINOSITY), options=ALL)
catalog('icon-loose-all-other', {**single(), 'Other.appiconset': single()['AppIcon.appiconset']},
        options=[*ALL, '--alternate-app-icon', 'Other'])
catalog('icon-loose-all-other-sized', {**sized(), 'Other.appiconset': icons(*PHONE, *PAD, STORE)['AppIcon.appiconset']},
        options=[*ALL, '--alternate-app-icon', 'Other'])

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

# How images are divided over several atlases, at each scale: random shapes, the same shape many
# times, and long ones.
def shapes(count, low, high, thin=False):
    side = lambda: round(math.exp(pick.uniform(math.log(low), math.log(high))))
    return [(side(), max(1, side() // 8) if thin else side()) for _ in range(count)]


groups = {f'random-{low}-{high}-{number}': shapes(60, low, high) for number in range(3)
          for low, high in ((3, 30), (3, 60), (10, 60), (30, 60), (5, 90), (30, 120), (60, 130))}
groups |= {f'thin-{number}': shapes(60, 8, 200, thin=True) for number in range(3)}
groups |= {f'same-{w}x{h}': [(w, h)] * count for w, h, count in (
    (10, 10, 400), (16, 16, 160), (20, 20, 100), (31, 31, 50), (32, 32, 50), (33, 33, 50), (45, 45, 30), (64, 64, 20),
    (90, 90, 8), (96, 96, 8), (100, 20, 30), (20, 100, 30), (12, 80, 40))}
groups |= {f'pair-{w}x{h}': [(w, h), (12, 10)] for w, h in (
    *((side, side) for side in (131, 133, 134, 135, 136, 180, 186, 189, 190, 191, 192, 210, 225, 231, 232, 233, 234, 240)),
    (200, 90), (300, 20), (20, 300), (1000, 5), (600, 30),
    (18000, 1), (3, 3), (1, 1))}
for name, sizes in groups.items():
    catalog('group-' + name, {f'S{w}x{h}n{n}.imageset': images(*scales, pixels=(w, h)) for n, (w, h) in enumerate(sizes)})

# Which images share an atlas
kinds = {'plain': {}, 'dark': DARK, 'pad': {"idiom": "ipad"}, 'phone': {"idiom": "iphone"}, 'french': {"locale": "fr"},
         'left': {"language-direction": "left-to-right"}, 'wide': {"display-gamut": "display-P3"},
         'compact': {"width-class": "compact"}, 'memory': {"memory": "4GB"},
         'inset': {"alignment-insets": {"top": 1, "left": 2, "bottom": 3, "right": 4}}}
catalog('mixed-kinds', {f'{kind.title()}{n}.imageset': images(keys, pixels=(20 + n, 24)) for kind, keys in kinds.items()
                        for n in range(3)})
catalog('mixed-render', {f'{mode.title()}{n}.imageset': {**images({}, pixels=(20 + n, 24)),
                                                       "properties": {"template-rendering-intent": mode}}
                         for mode in ('template', 'original') for n in range(3)})
samples = {'opaque': (4, lambda x, y: (x * 9 & 255, y * 7 & 255, 40, 255)), 'alpha': (4, lambda x, y: (x * 9 & 255, y * 7 & 255, 40, 200)),
           'clear': (4, lambda x, y: (0, 0, 0, 0)), 'edge': (4, lambda x, y: (200, 9, 9, 255 * (3 < x < 15 and 5 < y < 12))),
           'gray': (1, lambda x, y: (x * 9 & 255,)), 'grayalpha': (2, lambda x, y: (x * 9 & 255, 128)),
           'grayrgb': (3, lambda x, y: (x * 9 & 255,) * 3), 'flat': (3, lambda x, y: (10, 90, 200))}
for sort in (*samples, 'all'):
    root = os.path.join(out, f'mixed-{sort}.xcassets')
    chosen = samples if sort == 'all' else {sort: samples[sort]}
    for kind, (channels, pixel) in chosen.items():
        for n in range(3):
            png(os.path.join(root, f'{kind.title()}{n}.imageset', 'i.png'), 20 + n, 24, pixel, channels)
    catalog(f'mixed-{sort}', {f'{kind.title()}{n}.imageset': {"images": [{"idiom": "universal", "filename": "i.png"}]}
                              for kind in chosen for n in range(3)})

# The numbers of more key values
values = {'memory': ('2GB', '3GB', '8GB', '12GB', '16GB'),
          'graphics-feature-set': ('metal1v2', 'metal2v2', 'metal2v3', 'metal2v4', 'metal4v1', 'metal5v1',
                                   *(f'apple{n}' for n in range(1, 11)))}
for key, choices in values.items():
    for value in choices:
        catalog(f'value-{key}-{value}', {'I.imageset': images({}, {key: value})})
for idiom, subtype, scale in (('iphone', 'retina4', '2x'), ('iphone', 'retina4_7', '2x'), ('iphone', 'retina5_5', '3x'),
                              ('iphone', '667h', '2x'), ('iphone', '736h', '3x'), ('iphone', '2436h', '3x'),
                              ('iphone', '2688h', '3x'), ('iphone', '1792h', '2x')):
    keys = {"idiom": idiom, "scale": scale}
    catalog(f'value-subtype-{subtype}', {'I.imageset': images(keys, {**keys, "subtype": subtype})})
catalog('value-direction-rtl', {'I.imageset': images({"language-direction": "right-to-left"})})
for kind in ('automatic', 'lossless', 'lossy', 'gpu-optimized-best', 'gpu-optimized-smallest'):
    catalog(f'value-compression-{kind}', {f'I{n}.imageset': {**images({}, pixels=(n, n)), "properties": {"compression-type": kind}}
                                          for n in (20, 21, 200)})

for number in (1, 2):
    catalog(f'again-{number}', {f'Asset{n}.colorset': PLAIN for n in range(60)})

with concurrent.futures.ThreadPoolExecutor(3) as pool:
    list(pool.map(lambda job: actool(*job), jobs))
