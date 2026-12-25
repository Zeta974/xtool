# The picture every photo of the probe shows, for make-assets.py and make-extra.py.
import os

from PIL import Image, ImageDraw

P3 = Image.open(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                             '../../ColorProbe/Probe/Assets.xcassets/P3Profile.imageset/p3.png')).info['icc_profile']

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
