import json, os, struct, zlib, sys
root = sys.argv[1]
os.makedirs(root, exist_ok=True)

def s15(x): return struct.pack('>i', round(x * 65536))
def tag_xyz(x, y, z): return b'XYZ ' + b'\0'*4 + s15(x) + s15(y) + s15(z)
def tag_para_srgb():
    return b'para' + b'\0'*4 + struct.pack('>HH', 3, 0) + b''.join(s15(v) for v in (2.4, 1/1.055, 0.055/1.055, 1/12.92, 0.04045))
def tag_curv_gamma(g):
    return b'curv' + b'\0'*4 + struct.pack('>IH', 1, round(g * 256)) + b'\0\0'
def tag_mluc(text):
    s = text.encode('utf-16-be')
    return b'mluc' + b'\0'*4 + struct.pack('>II', 1, 12) + b'enUS' + struct.pack('>II', len(s), 28) + s
def icc(desc, rgb, trc, gray=False):
    tags = [(b'desc', tag_mluc(desc)), (b'cprt', tag_mluc('No copyright, use freely')),
            (b'wtpt', tag_xyz(0.9642, 1.0, 0.8249))]
    if gray:
        tags.append((b'kTRC', trc))
    else:
        tags += [(b'rXYZ', tag_xyz(*rgb[0])), (b'gXYZ', tag_xyz(*rgb[1])), (b'bXYZ', tag_xyz(*rgb[2])),
                 (b'rTRC', trc), (b'gTRC', trc), (b'bTRC', trc)]
    n = len(tags)
    off = 128 + 4 + 12 * n
    table, data = b'', b''
    for sig, body in tags:
        while len(body) % 4: body += b'\0'
        table += sig + struct.pack('>II', off + len(data), len(body))
        data += body
    size = off + len(data)
    hdr = struct.pack('>I', size) + b'\0'*4 + struct.pack('>I', 0x04300000) + b'mntr' + \
          (b'GRAY' if gray else b'RGB ') + b'XYZ ' + b'\0'*12 + b'acsp' + b'\0'*4 + b'\0'*4 + \
          b'\0'*4 + b'\0'*4 + b'\0'*8 + struct.pack('>I', 0) + s15(0.9642) + s15(1.0) + s15(0.8249) + b'\0'*4
    hdr += b'\0' * (128 - len(hdr))
    return hdr + struct.pack('>I', n) + table + data

P3 = icc('Display P3 (probe)', [(0.515102, 0.241182, -0.001050), (0.291965, 0.692236, 0.041882), (0.157153, 0.066582, 0.784378)], tag_para_srgb())
ADOBE = icc('Adobe RGB 1998 compatible (probe)', [(0.60974, 0.31111, 0.01947), (0.20528, 0.62567, 0.06087), (0.14919, 0.06322, 0.74457)], tag_curv_gamma(563/256))
GRAY22 = icc('Gray gamma 2.2 (probe)', None, tag_curv_gamma(2.2), gray=True)

def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
def png(path, w, h, pixel, ctype=2, depth=8, extra=()):
    raw = b''
    for y in range(h):
        raw += b'\0' + b''.join(pixel(x, y) for x in range(w))
    out = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, depth, ctype, 0, 0, 0))
    for t, d in extra: out += chunk(t, d)
    out += chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')
    open(path, 'wb').write(out)
def iccp(name, prof): return (b'iCCP', name + b'\0\0' + zlib.compress(prof))

def rgb(r, g, b): return lambda x, y: bytes((r, g, b))
# Left half one color, right half another, so both are visible on device.
def split(a, b): return lambda x, y: bytes(a if x < 16 else b)

def write_json(p, o):
    with open(p, 'w') as f: json.dump(o, f, indent=2); f.write('\n')

assets = os.path.join(root, 'Probe', 'Assets.xcassets')
os.makedirs(assets, exist_ok=True)
write_json(os.path.join(assets, 'Contents.json'), {"info": {"author": "xcode", "version": 1}})

def colorset(name, colors):
    d = os.path.join(assets, name + '.colorset'); os.makedirs(d, exist_ok=True)
    write_json(os.path.join(d, 'Contents.json'), {"colors": colors, "info": {"author": "xcode", "version": 1}})
def c(space, comps, **kw):
    e = {"color": {"color-space": space, "components": comps}, "idiom": kw.pop('idiom', 'universal')}
    e.update(kw); return e
RGBA = lambda r, g, b, a="1.000": {"alpha": a, "blue": b, "green": g, "red": r}
LIGHT = [{"appearance": "luminosity", "value": "light"}]
DARK = [{"appearance": "luminosity", "value": "dark"}]
HC = [{"appearance": "contrast", "value": "high"}]

colorset('AccentColor', [c('srgb', RGBA("0.900", "0.300", "0.100"))])
colorset('SRGBFloat', [c('srgb', RGBA("0.200", "0.400", "0.800"))])
colorset('SRGBHex', [c('srgb', RGBA("0x33", "0x66", "0xCC"))])
colorset('SRGBInt', [c('srgb', RGBA("51", "102", "204"))])
colorset('SRGBAlpha', [c('srgb', RGBA("1.000", "0.000", "0.000", "0.500"))])
colorset('DisplayP3', [c('display-p3', RGBA("1.000", "0.000", "0.000"))])
colorset('GamutPair', [c('srgb', RGBA("0.000", "0.800", "0.000")),
                       c('display-p3', RGBA("0.000", "1.000", "0.000"), **{"display-gamut": "display-P3"})])
colorset('GrayGamma', [c('gray-gamma-22', {"alpha": "1.000", "white": "0.500"})])
colorset('ExtendedSRGB', [c('extended-srgb', RGBA("1.200", "-0.100", "0.000"))])
colorset('ExtendedLinear', [c('extended-linear-srgb', RGBA("0.500", "0.200", "0.050"))])
colorset('ExtendedGray', [c('extended-gray', {"alpha": "1.000", "white": "0.250"})])
colorset('LightDark', [c('srgb', RGBA("1.000", "0.800", "0.000")),
                       c('srgb', RGBA("0.000", "0.200", "0.600"), appearances=DARK)])
colorset('AnyLightDark', [c('srgb', RGBA("0.500", "0.500", "0.500")),
                          c('srgb', RGBA("1.000", "0.800", "0.000"), appearances=LIGHT),
                          c('srgb', RGBA("0.000", "0.200", "0.600"), appearances=DARK)])
colorset('HighContrast', [c('srgb', RGBA("0.600", "0.000", "0.600")),
                          c('srgb', RGBA("0.300", "0.000", "0.300"), appearances=HC),
                          c('srgb', RGBA("0.900", "0.500", "0.900"), appearances=DARK),
                          c('srgb', RGBA("1.000", "0.800", "1.000"), appearances=DARK + HC)])
colorset('PerDevice', [c('srgb', RGBA("0.100", "0.100", "0.100")),
                       c('srgb', RGBA("0.000", "0.500", "0.500"), idiom='iphone'),
                       c('srgb', RGBA("0.500", "0.000", "0.500"), idiom='ipad')])
colorset('SystemReference', [{"color": {"platform": "ios", "reference": "systemTealColor"}, "idiom": "universal"}])
colorset('SystemLabelReference', [{"color": {"platform": "ios", "reference": "labelColor"}, "idiom": "universal"}])

def imageset(name, files, extra_images=None):
    d = os.path.join(assets, name + '.imageset'); os.makedirs(d, exist_ok=True)
    images = []
    for fname, painter in files:
        painter(os.path.join(d, fname))
        images.append({"filename": fname, "idiom": "universal"})
    write_json(os.path.join(d, 'Contents.json'), {"images": extra_images or images, "info": {"author": "xcode", "version": 1}})

RED, GREEN = (255, 0, 0), (0, 200, 0)
imageset('PlainSRGB', [('plain.png', lambda p: png(p, 32, 32, split(RED, GREEN)))])
imageset('SRGBChunk', [('srgbchunk.png', lambda p: png(p, 32, 32, split(RED, GREEN), extra=[(b'sRGB', b'\0')]))])
imageset('GammaChunk', [('gamma.png', lambda p: png(p, 32, 32, split(RED, (128, 128, 128)), extra=[(b'gAMA', struct.pack('>I', 55556))]))])
imageset('P3Profile', [('p3.png', lambda p: png(p, 32, 32, split(RED, GREEN), extra=[iccp(b'Display P3', P3)]))])
imageset('AdobeProfile', [('adobe.png', lambda p: png(p, 32, 32, split(RED, GREEN), extra=[iccp(b'Adobe RGB', ADOBE)]))])
imageset('GrayPNG', [('gray.png', lambda p: png(p, 32, 32, lambda x, y: bytes((64 if x < 16 else 192,)), ctype=0))])
imageset('GrayProfile', [('grayicc.png', lambda p: png(p, 32, 32, lambda x, y: bytes((64 if x < 16 else 192,)), ctype=0, extra=[iccp(b'Gray', GRAY22)]))])
imageset('Deep16', [('deep.png', lambda p: png(p, 32, 32, lambda x, y: struct.pack('>HHH', 65535, 0, 0) if x < 16 else struct.pack('>HHH', 0, 51400, 0), depth=16))])
d = os.path.join(assets, 'Palette.imageset'); os.makedirs(d, exist_ok=True)
write_json(os.path.join(d, 'Contents.json'), {"images": [{"filename": "palette.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}})
# Indexed (palette) PNG with a transparent entry.
raw = b''.join(b'\0' + bytes(0 if x < 10 else 1 if x < 20 else 2 for x in range(32)) for y in range(32))
out = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 32, 32, 8, 3, 0, 0, 0))
out += chunk(b'PLTE', bytes((255, 0, 0, 0, 0, 255, 255, 255, 0))) + chunk(b'tRNS', bytes((255, 128, 0)))
out += chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')
open(os.path.join(d, 'palette.png'), 'wb').write(out)
d = os.path.join(assets, 'GamutImages.imageset'); os.makedirs(d, exist_ok=True)
png(os.path.join(d, 'gamut-srgb.png'), 32, 32, split(RED, GREEN))
png(os.path.join(d, 'gamut-p3.png'), 32, 32, split(RED, GREEN), extra=[iccp(b'Display P3', P3)])
write_json(os.path.join(d, 'Contents.json'), {"images": [
    {"display-gamut": "sRGB", "filename": "gamut-srgb.png", "idiom": "universal"},
    {"display-gamut": "display-P3", "filename": "gamut-p3.png", "idiom": "universal"}],
    "info": {"author": "xcode", "version": 1}, "properties": {"localizable": False}})
# Template rendering intent: tinted by the accent/foreground color at runtime.
d = os.path.join(assets, 'Template.imageset'); os.makedirs(d, exist_ok=True)
png(os.path.join(d, 'template.png'), 32, 32, lambda x, y: bytes((0, 0, 0, 255 if (x - 16) ** 2 + (y - 16) ** 2 < 196 else 0)), ctype=6)
write_json(os.path.join(d, 'Contents.json'), {"images": [{"filename": "template.png", "idiom": "universal"}],
    "info": {"author": "xcode", "version": 1}, "properties": {"template-rendering-intent": "template"}})

# "Render As" on other kinds of image sets, to check how actool marks them.
d = os.path.join(assets, 'Original.imageset'); os.makedirs(d, exist_ok=True)
png(os.path.join(d, 'original.png'), 32, 32, lambda x, y: bytes((0, 0, 0, 255 if (x - 16) ** 2 + (y - 16) ** 2 < 196 else 0)), ctype=6)
write_json(os.path.join(d, 'Contents.json'), {"images": [{"filename": "original.png", "idiom": "universal"}],
    "info": {"author": "xcode", "version": 1}, "properties": {"template-rendering-intent": "original"}})
d = os.path.join(assets, 'TemplateSVG.imageset'); os.makedirs(d, exist_ok=True)
with open(os.path.join(d, 'template.svg'), 'w') as f:
    f.write('<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><circle cx="16" cy="16" r="14" fill="#000"/></svg>\n')
write_json(os.path.join(d, 'Contents.json'), {"images": [{"filename": "template.svg", "idiom": "universal"}],
    "info": {"author": "xcode", "version": 1},
    "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"}})
d = os.path.join(assets, 'TemplateJPG.imageset'); os.makedirs(d, exist_ok=True)
from PIL import Image as PILImage
PILImage.new('RGB', (32, 32), (200, 30, 30)).save(os.path.join(d, 'template.jpg'), quality=90)
write_json(os.path.join(d, 'Contents.json'), {"images": [{"filename": "template.jpg", "idiom": "universal"}],
    "info": {"author": "xcode", "version": 1}, "properties": {"template-rendering-intent": "template"}})
