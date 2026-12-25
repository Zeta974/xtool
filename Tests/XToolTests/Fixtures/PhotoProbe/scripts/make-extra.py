#!/usr/bin/env python3
# Regenerates Extra: HEIC files that xcode-extra.py compiles alone. Needs Pillow, pillow-heif, numpy.
import io, os, shutil, struct, sys

import numpy as np
import pillow_heif
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pictures import P3, exif, picture, turned

pillow_heif.register_heif_opener()
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'Extra')
shutil.rmtree(out, ignore_errors=True)
os.makedirs(out)
random = np.random.default_rng(1)


def save(name, image, **options):
    image.save(os.path.join(out, name), **{"quality": 90, **options})


def blocks(colors, columns, size=16):
    """One square of `size` pixels per color."""
    grid = np.array(colors, np.uint8).reshape(-1, columns, np.array(colors).shape[-1])
    return Image.fromarray(np.kron(grid, np.ones((size, size, 1), np.uint8)))


def noise(width=128, height=128, mode='RGB'):
    return Image.fromarray(random.integers(0, 256, (height, width, 3), np.uint8)).convert(mode)


# How Xcode turns colors into 5 bits each: every gray, many colors, every kind of color coding
grays = blocks([[v, v, v] for v in range(256)], 16)
colors = blocks(random.integers(0, 256, (400, 3)), 20)
save('grays.heic', grays.convert('L'), quality=100)
save('grays-color.heic', grays, quality=100)
save('colors.heic', colors, quality=100)
save('colors-p3.heic', colors, quality=100, icc_profile=P3)
for matrix, name in ((1, '709'), (6, '601'), (9, '2020')):
    for full in (0, 1):
        save(f'colors-{name}-{"full" if full else "limited"}.heic', colors, quality=100,
             matrix_coefficients=matrix, full_range_flag=full)
for chroma in (420, 422, 444):
    save(f'noise-{chroma}.heic', noise(), quality=100, chroma=chroma)
save('noise-gray.heic', noise(mode='L'), quality=100)

# Sizes
for width, height in ((1, 1), (8, 8), (16, 16), (20, 20), (31, 31), (32, 32), (33, 33), (44, 44), (45, 45), (46, 46),
                      (64, 64), (95, 63), (100, 100), (128, 128), (200, 150)):
    save(f'size-{width}x{height}.heic', picture(960, 640).resize((width, height)))
save('size-3000x2000.heic', picture(3000, 2000), quality=50)

# See-through
gray = Image.new('RGBA', (64, 64), (128, 128, 128, 128))
save('alpha-flat.heic', gray, quality=100)
save('alpha-opaque.heic', picture(mode='RGBA'))
see_through = noise(64, 64, 'RGBA')
see_through.putalpha(Image.linear_gradient('L').resize((64, 64)))
save('alpha-noise.heic', see_through, quality=100)
see_through = picture(960, 640, 'RGBA')
see_through.putalpha(Image.linear_gradient('L').resize((960, 640)))
save('alpha-large.heic', see_through)

# What a camera adds
xmp = (b'<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF '
       b'xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" '
       b'xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:CreatorTool="xtool"/></rdf:RDF></x:xmpmeta><?xpacket end="w"?>')
info = Image.Exif()
info[0x010F], info[0x0110], info[0x0112], info[0x0132] = 'xtool', 'Probe', 6, '2025:12:25 10:00:00'
info[0x011A] = info[0x011B] = 72.0
info[0x0128] = 2
info.get_ifd(0x8769).update({0x829A: 0.01, 0x829D: 1.8, 0x8827: 100, 0x9003: '2025:12:25 10:00:00', 0xA001: 1,
                             0xA002: 64, 0xA003: 96})
info.get_ifd(0x8825).update({1: 'N', 2: (48.0, 51.0, 30.0), 3: 'E', 4: (2.0, 17.0, 40.0)})
save('exif.heic', turned(6), exif=info.tobytes())
save('xmp.heic', picture(), xmp=xmp)
save('exif-xmp.heic', picture(), exif=exif(1), xmp=xmp)
save('thumbnail.heic', picture(960, 640), thumbnails=[256])
save('several.heic', picture(), save_all=True, append_images=[noise(96, 64)])
save('several-second.heic', picture(), save_all=True, append_images=[noise(96, 64)], primary_index=1)
save('deep.heic', Image.fromarray(np.asarray(picture(mode='L')).astype(np.uint16) * 257), quality=100)


# A photo as an iPhone writes it: tiles put together by a grid, turned, with a thumbnail and a gain map
def box(kind, *parts):
    body = b''.join(parts)
    return struct.pack('>I4s', len(body) + 8, kind) + body


def full(kind, flags, *parts, version=0):
    return box(kind, struct.pack('>I', version << 24 | flags), *parts)


def coded(image, **options):
    """The hvcC box and the coded picture of a HEIC with one image."""
    file = io.BytesIO()
    image.save(file, 'HEIF', **{"quality": 80, **options})
    data = file.getvalue()
    start = data.index(b'hvcC') - 4
    return data[start:start + struct.unpack('>I', data[start:start + 4])[0]], data[data.index(b'mdat') + 4:]


def camera(name, width, height, tile=512, angle=0, extras=True, profile=P3):
    image = picture(width, height)
    columns, rows = -(-width // tile), -(-height // tile)
    whole = Image.new('RGB', (columns * tile, rows * tile))
    whole.paste(image)
    items, properties, links, references = [], [], [], []  # items: (id, type, flags, data, in idat, name)

    def use(item, *kinds):
        found = []
        for essential, content in kinds:
            if content not in properties:
                properties.append(content)
            found.append(essential << 7 | properties.index(content) + 1)
        links.append(struct.pack('>HB', item, len(found)) + bytes(found))

    pixi = full(b'pixi', 0, b'\x03\x08\x08\x08')
    colr = box(b'colr', b'prof', profile)
    size = lambda w, h: full(b'ispe', 0, struct.pack('>II', w, h))
    count = columns * rows
    for i in range(count):
        x, y = i % columns * tile, i // columns * tile
        hvcc, data = coded(whole.crop((x, y, x + tile, y + tile)))
        items.append((i + 1, b'hvc1', 1, data, False))
        use(i + 1, (0, size(tile, tile)), (0, colr), (1, hvcc))
    grid = count + 1
    items.append((grid, b'grid', 0, struct.pack('>4B2H', 0, 0, rows - 1, columns - 1, width, height), True))
    turn = [(1, box(b'irot', bytes([angle])))]
    use(grid, (0, colr), (0, size(width, height)), *turn, (0, pixi))
    references.append(box(b'dimg', struct.pack(f'>HH{count}H', grid, count, *range(1, count + 1))))
    if extras:
        small = image.resize((320, 240))
        hvcc, data = coded(small)
        items.append((grid + 1, b'hvc1', 0, data, False))
        use(grid + 1, (0, size(320, 240)), (0, colr), (1, hvcc), *turn, (0, pixi))
        references.append(box(b'thmb', struct.pack('>HHH', grid + 1, 1, grid)))
        items.append((grid + 2, b'Exif', 1, struct.pack('>I', 6) + b'Exif\0\0' + info.tobytes()[6:], False))
        references.append(box(b'cdsc', struct.pack('>HHH', grid + 2, 1, grid)))
        gain = image.convert('L').resize((width // 2, height // 2))
        hvcc, data = coded(gain)
        items.append((grid + 3, b'hvc1', 1, data, False))
        gain_type = full(b'auxC', 0, b'urn:com:apple:photo:2020:aux:hdrgainmap\0')
        use(grid + 3, (0, size(width // 2, height // 2)), (1, hvcc), *turn, (0, full(b'pixi', 0, b'\x01\x08')), (0, gain_type))
        references.append(box(b'auxl', struct.pack('>HHH', grid + 3, 1, grid)))

    ftyp = box(b'ftyp', b'heic', bytes(4), b'mif1MiPrmiafMiHBheic')

    def meta(start):
        offsets, inside, outside = b'', b'', start
        for item, kind, flags, data, in_idat in items:
            offsets += struct.pack('>HHHHII', item, 1 if in_idat else 0, 0, 1, len(inside) if in_idat else outside, len(data))
            if in_idat:
                inside += data
            else:
                outside += len(data)
        return full(b'meta', 0,
                    full(b'hdlr', 0, bytes(4), b'pict', bytes(13)),
                    box(b'dinf', full(b'dref', 0, struct.pack('>I', 1), full(b'url ', 1))),
                    full(b'pitm', 0, struct.pack('>H', grid)),
                    full(b'iinf', 0, struct.pack('>H', len(items)),
                         *(full(b'infe', flags, struct.pack('>HH4s', item, 0, kind), b'\0', version=2)
                           for item, kind, flags, _, _ in items)),
                    full(b'iref', 0, *references),
                    box(b'iprp', box(b'ipco', *properties), full(b'ipma', 0, struct.pack('>I', len(links)), *links)),
                    box(b'idat', inside),
                    full(b'iloc', 0, b'\x44\x00', struct.pack('>H', len(items)), offsets, version=1))

    head = len(ftyp) + len(meta(0)) + 8
    with open(os.path.join(out, name), 'wb') as f:
        f.write(ftyp + meta(head) + box(b'mdat', *(data for _, _, _, data, in_idat in items if not in_idat)))


camera('grid.heic', 1200, 900, extras=False)
camera('grid-turned.heic', 1200, 900, angle=3, extras=False)
camera('camera.heic', 1200, 900, angle=3)

# Other kinds of image files
for extension in ('gif', 'tiff', 'bmp', 'webp'):
    save(f'other.{extension}', picture())
