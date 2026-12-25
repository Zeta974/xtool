#!/usr/bin/env python3
# Regenerates Probe/Assets.xcassets. Needs Pillow and pillow-heif.
# Every photo shows the same picture once it is turned the way its file says.
import io, json, os, shutil, struct, sys, zlib

import pillow_heif
from PIL import Image, ImageCms, ImageDraw

pillow_heif.register_heif_opener()
here = os.path.dirname(os.path.abspath(__file__))
catalog = os.path.join(here, '..', 'Probe', 'Assets.xcassets')
INFO = {"info": {"author": "xcode", "version": 1}}
P3 = Image.open(os.path.join(here, '../../ColorProbe/Probe/Assets.xcassets/P3Profile.imageset/p3.png')).info['icc_profile']

# What was done to the picture's pixels, so that a viewer following the orientation undoes it
T = Image.Transpose
STORED = {1: None, 2: T.FLIP_LEFT_RIGHT, 3: T.ROTATE_180, 4: T.FLIP_TOP_BOTTOM,
          5: T.TRANSPOSE, 6: T.ROTATE_90, 7: T.TRANSVERSE, 8: T.ROTATE_270}


def picture(width=96, height=64, mode='RGB'):
    """An F on blue, with a red top left corner and a green bottom right one."""
    image = Image.new('RGB', (width, height), (30, 80, 200))
    draw = ImageDraw.Draw(image)
    u = height // 8
    draw.rectangle((0, 0, 2 * u - 1, 2 * u - 1), fill=(230, 30, 30))
    draw.rectangle((width - 2 * u, height - 2 * u, width - 1, height - 1), fill=(30, 200, 60))
    for box in ((4, 1, 5, 6), (6, 1, 8, 1), (6, 3, 7, 3)):
        draw.rectangle((box[0] * u, box[1] * u, (box[2] + 1) * u - 1, (box[3] + 1) * u - 1), fill=(255, 255, 255))
    return image.convert(mode)


def exif(orientation):
    data = Image.Exif()
    data[0x0112] = orientation
    return data.tobytes()


def turned(orientation, **options):
    image = picture(**options)
    return image.transpose(STORED[orientation]) if STORED[orientation] is not None else image


def add(name, filename, image, **options):
    folder = os.path.join(catalog, name + '.imageset')
    os.makedirs(folder)
    with open(os.path.join(folder, 'Contents.json'), 'w') as f:
        json.dump({"images": [{"filename": filename, "idiom": "universal"}], **INFO}, f, indent=2)
    path = os.path.join(folder, filename)
    image.save(path, **options)
    return path


shutil.rmtree(catalog, ignore_errors=True)
os.makedirs(catalog)
with open(os.path.join(catalog, 'Contents.json'), 'w') as f:
    json.dump(INFO, f, indent=2)

for n in STORED:
    add(f'JPEG{n}', f'jpeg{n}.jpg', turned(n), quality=90, exif=exif(n))
    add(f'HEIC{n}', f'heic{n}.heic', turned(n), quality=90, exif=exif(n))
for n in (1, 3, 6, 7):
    path = add(f'PNG{n}', f'png{n}.png', turned(n))
    data, body = open(path, 'rb').read(), exif(n)[6:]
    chunk = struct.pack('>I', len(body)) + b'eXIf' + body + struct.pack('>I', zlib.crc32(b'eXIf' + body))
    with open(path, 'wb') as f:  # after IHDR
        f.write(data[:33] + chunk + data[33:])

add('JPEGPlain', 'plain.jpg', picture(), quality=90)
add('JPEGGray', 'gray.jpg', picture(mode='L'), quality=90)
add('JPEGCMYK', 'cmyk.jpg', picture(mode='CMYK'), quality=90)
add('JPEGProgressive', 'progressive.jpg', picture(), quality=90, progressive=True)
add('JPEGP3', 'p3.jpg', picture(), quality=90, icc_profile=P3)
add('JPEGLarge', 'large.jpg', picture(960, 640), quality=80)
add('HEICPlain', 'plain.heic', picture(), quality=90)
add('HEICExtension', 'plain.heif', picture(), quality=90)
add('HEICGray', 'gray.heic', picture(mode='L'), quality=90)
add('HEICP3', 'p3.heic', picture(), quality=90, icc_profile=P3)
add('HEICLarge', 'large.heic', picture(960, 640), quality=80)
see_through = picture(mode='RGBA')
see_through.putalpha(Image.linear_gradient('L').resize(see_through.size))
add('HEICAlpha', 'alpha.heic', see_through, quality=90)
