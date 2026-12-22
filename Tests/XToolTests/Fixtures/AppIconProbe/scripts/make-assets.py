#!/usr/bin/env python3
"""Regenerates Probe/Assets.xcassets (standard library only)."""
import json, os, random, struct, zlib

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'Probe', 'Assets.xcassets')
info = {'author': 'xcode', 'version': 1}

def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))

def png(path, size, block, colors, ctype, extra=()):
    """`colors(rng)` gives the bytes of one random pixel, repeated over a block."""
    rng = random.Random(os.path.basename(path))
    raw = b''
    for by in range((size + block - 1) // block):
        row = b''.join(colors(rng) * block for _ in range((size + block - 1) // block))
        row = b'\0' + row[:size * {0: 1, 2: 3, 6: 4}[ctype]]
        raw += row * min(block, size - by * block)
    out = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, ctype, 0, 0, 0))
    for t, d in extra: out += chunk(t, d)
    with open(path, 'wb') as f: f.write(out + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))

def display_p3():
    fixed = lambda v: struct.pack('>i', round(v * 65536))
    xyz = lambda *v: b'XYZ \0\0\0\0' + b''.join(map(fixed, v))
    curve = b'para\0\0\0\0' + struct.pack('>HH', 3, 0) + b''.join(
        map(fixed, (2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045)))
    tags = [(b'wtpt', xyz(0.9642, 1, 0.8249)), (b'rXYZ', xyz(0.51512, 0.2412, -0.00105)),
            (b'gXYZ', xyz(0.29198, 0.69225, 0.04189)), (b'bXYZ', xyz(0.1571, 0.06657, 0.78407)),
            (b'rTRC', curve), (b'gTRC', curve), (b'bTRC', curve),
            (b'desc', b'desc\0\0\0\0' + struct.pack('>I', 11) + b'Display P3\0' + bytes(79))]
    table, body, offset = struct.pack('>I', len(tags)), b'', 132 + 12 * len(tags)
    for name, data in tags:
        data += bytes(-len(data) % 4)
        table += name + struct.pack('>II', offset + len(body), len(data))
        body += data
    header = struct.pack('>I4sI4s4s4s', 132 + len(table) - 4 + len(body), b'appl', 0x02100000, b'mntr', b'RGB ', b'XYZ ')
    header += bytes(12) + b'acsp' + bytes(28) + xyz(0.9642, 1, 0.8249)[8:]
    return header + bytes(128 - len(header)) + table + body

def iconset(name, images):
    d = os.path.join(root, name + '.appiconset')
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, 'Contents.json'), 'w') as f: json.dump({'images': images, 'info': info}, f, indent=2)
    return d

def single(name, block, colors, ctype, extra=()):
    file = name + '.png'
    d = iconset(name, [{'filename': file, 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}])
    png(os.path.join(d, file), 1024, block, colors, ctype, extra)

color = lambda rng: bytes(rng.randrange(256) for _ in range(3))
gray = lambda rng: bytes([rng.randrange(256)]) * 3
alpha = lambda rng: bytes(rng.randrange(256) for _ in range(4))

os.makedirs(root, exist_ok=True)
with open(os.path.join(root, 'Contents.json'), 'w') as f: json.dump({'info': info}, f, indent=2)
single('AppIcon', 8, color, 2)
single('IconGray', 4, gray, 2)
single('IconAlpha', 16, alpha, 6)
single('IconP3', 32, color, 2, [(b'iCCP', b'Display P3\0\0' + zlib.compress(display_p3()))])

sizes = [('iphone', p, s) for p in ('20', '29', '40', '60') for s in (2, 3)]
sizes += [('ipad', p, s) for p in ('20', '29', '40', '76') for s in (1, 2)] + [('ipad', '83.5', 2)]
images, files = [], {}
for idiom, points, scale in sizes + [('ios-marketing', '1024', 1)]:
    pixels = round(float(points) * scale)
    files[pixels] = f'sized-{pixels}.png'
    images.append({'filename': files[pixels], 'idiom': idiom, 'scale': f'{scale}x', 'size': f'{points}x{points}'})
d = iconset('IconSized', images)
for pixels, file in files.items(): png(os.path.join(d, file), pixels, 8, color, 2)
