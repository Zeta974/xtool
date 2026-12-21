# Regenerates Probe/Assets.xcassets.
# Usage: python3 scripts/make-assets.py <AssetKindsProbe folder>
import json, os, struct, sys, zlib

root = sys.argv[1]
assets = os.path.join(root, 'Probe', 'Assets.xcassets')
os.makedirs(assets, exist_ok=True)

def write_json(p, o):
    with open(p, 'w') as f: json.dump(o, f, indent=2); f.write('\n')
INFO = {"author": "xcode", "version": 1}
write_json(os.path.join(assets, 'Contents.json'), {"info": INFO})

def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
def png(path, w, h, pixel):
    raw = b''.join(b'\0' + b''.join(pixel(x, y) for x in range(w)) for y in range(h))
    out = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0))
    out += chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')
    open(path, 'wb').write(out)

# A frame: red border `edge` pixels wide, blue inside, a green dot in the middle, so
# stretching and tiling look different on device.
def frame(w, h, edge):
    def px(x, y):
        if x < edge or y < edge or x >= w - edge or y >= h - edge: return bytes((220, 30, 30, 255))
        if (x + y) % 4 == 0: return bytes((30, 160, 60, 255))
        return bytes((40, 80, 220, 255))
    return px

def imageset(name, images, properties=None):
    d = os.path.join(assets, name + '.imageset'); os.makedirs(d, exist_ok=True)
    o = {"images": images, "info": INFO}
    if properties: o["properties"] = properties
    write_json(os.path.join(d, 'Contents.json'), o)
    return d

# Resizable images (Xcode: Slices in the attributes inspector).
def sliced(name, mode, insets, center=None, w=24, h=24, edge=6, scales=(1, 2, 3), alignment=None):
    d = os.path.join(assets, name + '.imageset'); os.makedirs(d, exist_ok=True)
    images = []
    for s in scales:
        fname = f'{name.lower()}@{s}x.png' if s > 1 else f'{name.lower()}.png'
        png(os.path.join(d, fname), w * s, h * s, frame(w * s, h * s, edge * s))
        resizing = {"mode": mode, "cap-insets": insets}
        if center: resizing["center"] = center
        e = {"filename": fname, "idiom": "universal", "scale": f'{s}x', "resizing": resizing}
        if alignment: e["alignment-insets"] = alignment
        images.append(e)
    write_json(os.path.join(d, 'Contents.json'), {"images": images, "info": INFO})

sliced('NinePartStretch', '9-part', {"bottom": 6, "left": 6, "right": 6, "top": 6},
       {"mode": "stretch", "width": 1, "height": 1})
sliced('NinePartTile', '9-part', {"bottom": 6, "left": 6, "right": 6, "top": 6},
       {"mode": "tile", "width": 4, "height": 4})
sliced('ThreePartH', '3-part-horizontal', {"left": 8, "right": 5},
       {"mode": "stretch", "width": 1}, w=30, h=12, edge=4)
sliced('ThreePartV', '3-part-vertical', {"bottom": 5, "top": 8},
       {"mode": "tile", "height": 2}, w=12, h=30, edge=4)
sliced('NinePartAlign', '9-part', {"bottom": 4, "left": 7, "right": 3, "top": 5},
       {"mode": "stretch", "width": 2, "height": 3}, alignment={"bottom": 1, "left": 2, "right": 0, "top": 3},
       scales=(2,))

# PDF images: one universal PDF, rasterised by actool at 1x/2x/3x, and the same with
# Preserve Vector Data (the PDF is kept too). 20x10 pt: red left half, blue right half.
def pdf(path):
    content = b'1 0 0 rg 0 0 10 10 re f 0 0 1 rg 10 0 10 10 re f 0 0.6 0 rg 8 3 4 4 re f\n'
    objs = [b'<< /Type /Catalog /Pages 2 0 R >>',
            b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
            b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 20 10] /Contents 4 0 R /Resources << >> >>',
            b'<< /Length %d >>\nstream\n' % len(content) + content + b'endstream']
    out = b'%PDF-1.4\n'
    offsets = []
    for i, o in enumerate(objs, 1):
        offsets.append(len(out))
        out += b'%d 0 obj\n' % i + o + b'\nendobj\n'
    xref = len(out)
    out += b'xref\n0 %d\n0000000000 65535 f \n' % (len(objs) + 1)
    out += b''.join(b'%010d 00000 n \n' % o for o in offsets)
    out += b'trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n' % (len(objs) + 1, xref)
    open(path, 'wb').write(out)

d = imageset('PDFRaster', [{"filename": "raster.pdf", "idiom": "universal"}])
pdf(os.path.join(d, 'raster.pdf'))
d = imageset('PDFVector', [{"filename": "vector.pdf", "idiom": "universal"}],
             {"preserves-vector-representation": True})
pdf(os.path.join(d, 'vector.pdf'))
d = imageset('PDFTemplate', [{"filename": "template.pdf", "idiom": "universal"}],
             {"template-rendering-intent": "template"})
pdf(os.path.join(d, 'template.pdf'))

# Data sets (NSDataAsset).
def dataset(name, entries):
    d = os.path.join(assets, name + '.dataset'); os.makedirs(d, exist_ok=True)
    data = []
    for fname, content, extra in entries:
        open(os.path.join(d, fname), 'wb').write(content)
        e = {"filename": fname, "idiom": "universal"}
        e.update(extra); data.append(e)
    write_json(os.path.join(d, 'Contents.json'), {"data": data, "info": INFO})

dataset('JSONData', [('config.json', b'{"probe": true, "values": [1, 2, 3]}\n',
                      {"universal-type-identifier": "public.json"})])
dataset('BinaryData', [('blob.bin', bytes(range(256)) * 4, {})])
dataset('TextData', [('hello.txt', 'Bonjour \u00e9t\u00e9\n'.encode(), {"universal-type-identifier": "public.plain-text"})])
dataset('PerIdiomData', [('any.txt', b'universal\n', {}), ('phone.txt', b'iphone\n', {"idiom": "iphone"})])
