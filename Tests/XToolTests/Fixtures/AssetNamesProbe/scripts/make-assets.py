# Regenerates Probe/Assets.xcassets: one small image or color per name.
# Usage: python3 scripts/make-assets.py <AssetNamesProbe folder>
import json, os, shutil, struct, sys, zlib

assets = os.path.join(sys.argv[1], 'Probe', 'Assets.xcassets')
INFO = {"author": "xcode", "version": 1}

def write_json(folder, value):
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, 'Contents.json'), 'w') as f:
        json.dump({**value, "info": INFO}, f, indent=2)
        f.write('\n')

def png(size, rgb):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    rows = (b'\0' + bytes(rgb) * size) * size
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>2I5B', size, size, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))

IMAGES = ['logo', 'my-icon', 'myIcon', 'my icon 2', 'snake_case_name', 'With Spaces', '3dots', 'default', 'self', 'init',
          'Type', 'Image', 'BackgroundImage', 'backgroundImages', 'TabBarColor', 'URLIcon', 'HTTPLogo', 'ABC', 'ABCDef',
          'X1Y2', 'iPhone', 'IPhone-Pro', 'UPPER_CASE', 'été', '🚀rocket', 'a.b', 'foo+bar', '_private', 'icon-', 'x',
          '2x', 'icon24px', 'icon-24-px', 'logo2Dark', 'Plain/inside', 'Space/inner', 'Space/Deep/leaf', 'lower space/leaf',
          'Space/logo', '---', 'arrow.left', 'Class', 'hash', 'name', 'bundle']
COLORS = ['brand', 'BrandColor2', 'TextColor', 'AccentColor', 'red', 'primary', 'systemMint', 'label', 'lightText',
          'Color', 'ButtonColors', 'Space/tint', 'Space/TintColor', 'logo', 'dark-mode', 'grey_100', 'grey 200', '500']

shutil.rmtree(assets, ignore_errors=True)
write_json(assets, {})
for group in ('Space', 'Space/Deep', 'lower space'):
    write_json(os.path.join(assets, group), {"properties": {"provides-namespace": True}})
write_json(os.path.join(assets, 'Plain'), {})
for i, name in enumerate(IMAGES):
    folder = os.path.join(assets, name + '.imageset')
    write_json(folder, {"images": [{"filename": "image.png", "idiom": "universal"}]})
    with open(os.path.join(folder, 'image.png'), 'wb') as f:
        f.write(png(40, (40 + i * 4, 200 - i * 4, 120)))
for i, name in enumerate(COLORS):
    write_json(os.path.join(assets, name + '.colorset'), {"colors": [{"idiom": "universal", "color": {
        "color-space": "srgb", "components": {"red": "1.000", "green": "%.3f" % (i / 20), "blue": "0.200", "alpha": "1.000"}}}]})
folder = os.path.join(assets, 'Config.dataset')
write_json(folder, {"data": [{"filename": "config.json", "idiom": "universal"}]})
with open(os.path.join(folder, 'config.json'), 'w') as f:
    f.write('{}\n')
ring = os.path.join(sys.argv[1], '..', 'SymbolProbe', 'Probe', 'Assets.xcassets', 'RingRegular.symbolset')
shutil.copytree(ring, os.path.join(assets, 'ring-symbol.symbolset'))
