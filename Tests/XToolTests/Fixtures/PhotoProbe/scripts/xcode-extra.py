#!/usr/bin/env python3
# Run on the Mac by xcode-reference.yml after the build. Compiles every photo of the probe alone,
# and some with other settings: scale, target, compression, slices, dark appearance, P3 screens.
# The workflow leaves *.car and *.png out of extra.zip, so results are renamed to *.compiled.
# Usage: xcode-extra.py <PhotoProbe folder> <output folder>
import glob, json, os, shutil, subprocess, sys

assets = os.path.join(os.path.abspath(sys.argv[1]), 'Probe', 'Assets.xcassets')
out = os.path.abspath(sys.argv[2])
INFO = {"info": {"author": "xcode", "version": 1}}
photos = {os.path.basename(os.path.dirname(p))[:-len('.imageset')]: p
          for p in sorted(glob.glob(os.path.join(assets, '*.imageset', '*'))) if not p.endswith('.json')}
extra = {os.path.basename(p): p for p in sorted(glob.glob(os.path.join(os.path.abspath(sys.argv[1]), 'Extra', '*')))}
photos.update(extra)


def write(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        json.dump(value, f)


def catalog(name, sets, target='18.0', devices=('iphone', 'ipad'), properties=None):
    """`sets` maps an image set's name to its (photo, keys of the entry) pairs."""
    root, folder = os.path.join(out, name + '.xcassets'), os.path.join(out, name)
    os.makedirs(folder, exist_ok=True)
    write(os.path.join(root, 'Contents.json'), INFO)
    for asset, entries in sets.items():
        images = []
        for photo, keys in entries:
            images.append({"idiom": "universal", "filename": os.path.basename(photos[photo]), **keys})
            os.makedirs(os.path.join(root, asset + '.imageset'), exist_ok=True)
            shutil.copy(photos[photo], os.path.join(root, asset + '.imageset'))
        write(os.path.join(root, asset + '.imageset', 'Contents.json'),
              {"images": images, **INFO, **({"properties": properties} if properties else {})})
    command = ['xcrun', 'actool', root, '--compile', folder, '--output-format', 'human-readable-text',
               '--notices', '--warnings', '--compress-pngs', '--minimum-deployment-target', target,
               '--platform', 'iphoneos']
    for device in devices:
        command += ['--target-device', device]
    result = subprocess.run(command, capture_output=True, text=True)
    with open(os.path.join(folder, 'log.txt'), 'w') as f:
        f.write(' '.join(command) + f'\nstatus {result.returncode}\n' + result.stdout + result.stderr)
    car = os.path.join(folder, 'Assets.car')
    if os.path.exists(car):
        info = subprocess.run(['xcrun', 'assetutil', '--info', car], capture_output=True, text=True).stdout
        with open(os.path.join(folder, 'info.json'), 'w') as f:
            f.write(info)
        os.rename(car, car + '.compiled')


for photo in photos:  # one-JPEG6, or extra-grid.heic for the files in Extra
    catalog(('extra-' if photo in extra else 'one-') + photo, {'Photo': [(photo, {})]})

slices = {"resizing": {"mode": "9-part", "cap-insets": {"top": 8, "left": 12, "bottom": 16, "right": 20},
                       "center": {"mode": "tile", "width": 10, "height": 6}}}
insets = {"alignment-insets": {"top": 1, "left": 2, "bottom": 3, "right": 4}}
dark = {"appearances": [{"appearance": "luminosity", "value": "dark"}]}
for kind in ('JPEG', 'HEIC', 'PNG'):
    plain, side = (f'{kind}Plain' if kind != 'PNG' else 'PNG1'), f'{kind}6'
    for target in ('12.0', '13.0', '17.0', '26.0'):
        catalog(f'target-{kind}-{target}', {'Photo': [(plain, {})], 'Side': [(side, {})]}, target)
    for compression in ('automatic', 'lossless', 'lossy', 'gpu-optimized-best', 'gpu-optimized-smallest'):
        catalog(f'compression-{kind}-{compression}', {'Photo': [(plain, {})], 'Side': [(side, {})]},
                properties={"compression-type": compression})
    catalog(f'slices-{kind}', {'Photo': [(plain, slices)], 'Side': [(side, slices)]})
    catalog(f'insets-{kind}', {'Photo': [(plain, insets)], 'Side': [(side, insets)]})
    catalog(f'scale-{kind}', {'Photo': [(plain, {"scale": "2x"}), (side, {"scale": "3x"})]})
    catalog(f'dark-{kind}', {'Photo': [(plain, {}), (side, dark)]})
    catalog(f'gamut-{kind}', {'Photo': [(plain, {"display-gamut": "sRGB"}), (side, {"display-gamut": "display-P3"})]})
    for mode in ('template', 'original'):
        catalog(f'render-{kind}-{mode}', {'Photo': [(plain, {})]}, properties={"template-rendering-intent": mode})
catalog('mixed', {name: [(name, {})] for name in ('JPEGPlain', 'JPEG6', 'HEICPlain', 'HEIC6', 'PNG1', 'PNG6', 'JPEGGray', 'HEICAlpha')})
