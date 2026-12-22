#!/usr/bin/env python3
# Run on the Mac by xcode-reference.yml after the build. Asks actool for the generated
# symbols of many more catalogs than one app can hold: names the build wouldn't compile
# with, every name in the UI frameworks' interfaces, and the options of the build settings.
# Usage: xcode-extra.py <AssetNamesProbe folder> <output folder>
import json, os, re, subprocess, sys

probe, out = map(os.path.abspath, sys.argv[1:3])
os.makedirs(out, exist_ok=True)
INFO = {"info": {"author": "xcode", "version": 1}}
IMAGE = open(os.path.join(probe, 'Probe', 'Assets.xcassets', 'logo.imageset', 'image.png'), 'rb').read()
COLOR = {"colors": [{"idiom": "universal", "color": {"color-space": "srgb", "components": {
    "red": "1.000", "green": "0.500", "blue": "0.200", "alpha": "1.000"}}}], **INFO}


def write(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        json.dump(value, f, ensure_ascii=False)


def catalog(name, images=(), colors=(), namespaces=(), folders=()):
    """Catalog `name`; names are paths in it. Folders in `namespaces` provide a namespace."""
    root = os.path.join(out, name + '.xcassets')
    write(os.path.join(root, 'Contents.json'), INFO)
    for path in namespaces:
        write(os.path.join(root, path, 'Contents.json'), {**INFO, "properties": {"provides-namespace": True}})
    for path in folders:
        write(os.path.join(root, path, 'Contents.json'), INFO)
    for path in images:
        folder = os.path.join(root, path + '.imageset')
        write(os.path.join(folder, 'Contents.json'),
              {"images": [{"filename": "image.png", "idiom": "universal"}], **INFO})
        with open(os.path.join(folder, 'image.png'), 'wb') as f:
            f.write(IMAGE)
    for path in colors:
        write(os.path.join(root, path + '.colorset', 'Contents.json'), COLOR)
    return root


def actool(name, catalogs, target='16.0', options=()):
    folder = os.path.join(out, name)
    os.makedirs(folder, exist_ok=True)
    command = ['xcrun', 'actool', *catalogs, '--compile', folder, '--output-format', 'human-readable-text',
               '--notices', '--warnings', '--target-device', 'iphone', '--minimum-deployment-target', target,
               '--platform', 'iphoneos', '--bundle-identifier', 'com.example.Hello',
               '--generate-swift-asset-symbols', os.path.join(folder, 'Symbols.swift'),
               '--generate-objc-asset-symbols', os.path.join(folder, 'Symbols.h'),
               '--generate-asset-symbol-index', os.path.join(folder, 'Index.plist'), *options]
    result = subprocess.run(command, capture_output=True, text=True)
    with open(os.path.join(folder, 'log.txt'), 'w') as f:
        f.write(' '.join(command) + f'\nstatus {result.returncode}\n' + result.stdout + result.stderr)


def words(sdk, *patterns):
    """Every identifier that starts in lowercase in these interface files of an SDK."""
    root = subprocess.run(['xcrun', '--sdk', sdk, '--show-sdk-path'], capture_output=True, text=True).stdout.strip()
    found = set()
    for path in patterns:
        with open(os.path.join(root, 'System/Library/Frameworks', path), errors='replace') as f:
            text = f.read()
        found |= set(re.findall(r'\b[a-z][A-Za-z0-9]*\b', text))
    return found


def unique(names):
    """File names that stay apart on a disk that ignores case."""
    seen, result = set(), []
    for name in sorted(names):
        if name.lower() not in seen:
            seen.add(name.lower())
            result.append(name)
    return result


# Names that clash with the frameworks' own.
swiftui = 'SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/arm64e-apple-ios.swiftinterface'
colors = words('iphoneos', 'UIKit.framework/Headers/UIColor.h', 'UIKit.framework/Headers/UIInterface.h') \
    | words('macosx', 'AppKit.framework/Versions/C/Headers/NSColor.h')
images = words('iphoneos', 'UIKit.framework/Headers/UIImage.h') \
    | words('macosx', 'AppKit.framework/Versions/C/Headers/NSImage.h')
try:
    colors |= {w for w in words('iphoneos', swiftui) if len(w) < 16}
except OSError as error:
    print(error, file=sys.stderr)
nsobject = {'description', 'debugDescription', 'hash', 'superclass', 'version', 'load', 'initialize', 'new', 'alloc',
            'copy', 'mutableCopy', 'conforms', 'instancesRespond', 'accessibilityIdentifier', 'accent', 'clear'}
colors, images = unique(colors | nsobject), unique(images | nsobject)
EXTENSIONS = ['--generate-swift-asset-symbol-extensions', 'YES']
actool('clash', [catalog('clash', images, colors)], options=EXTENSIONS)

# Keywords, as names and as namespaces.
keywords = '''Any Protocol Self Type actor any as associatedtype associativity async await borrowing break case catch
class consume consuming continue convenience copy default defer deinit deprecated didSet discard distributed do dynamic
each else enum extension fallthrough false fileprivate final for func get guard if import in indirect infix init inout
internal is isolated lazy left let macro mutating nil none nonisolated nonmutating open operator optional override
package postfix precedence precedencegroup prefix private protocol public repeat required rethrows return right self
sending set some static struct subscript super switch throw throws true try typealias unowned unsafe var weak where
while willSet yield some then'''.split()
keywords = unique(keywords)
actool('keywords', [catalog('keywords', keywords, [k + '-color' for k in keywords])])
spaces = [k[0].upper() + k[1:] for k in keywords] + ['String', 'Image', 'Color', 'ColorResource', 'Bundle', 'Foundation']
spaces = unique(spaces)
actool('namespaces', [catalog('namespaces', [s + '/x' for s in spaces], [s + '/y' for s in spaces], spaces)],
       options=EXTENSIONS)

# How names are split into words.
split = '''aB1c A1 a1 A1b a1B AB12 AB12c ABc1D x86_64 iOS17 IOS iOSApp MacOS HTML5Page A_b a_B A_B a__b __a a_ A.B A-B
AB-CD AB-cd ab-CD Ab-CD ABC-1 ABC1 1ABC 1A 1a 1-2 12_34 v1.2.3 a1b2c3 IMG_0001 IMG_1234_a icon@2x a/b~c a'b a,b a(b)
a[b] a&b a=b a#b a%b a$b $a a!b a;b "q" back\\slash Ünal Éa ÉCOLE école straße 日本語 日本 アイコン ñandú naïveIcon
αβγ Привет ПРИВЕТ приветМир é1 ❤️ 👨‍👩‍👧 a🚀b ①one ²two ½ a·b a—b a…b a\u00a0b a’b İstanbul ǅa ªb _ _1 1_ __ ___a_b A_1 a_1b
MyImage myImage Myimage my_image my-image image Images imageImage ImageColor ColorImage colorImage iconImage2 ABImage
ABCImage URLImage IMAGE MY_IMAGE Imagery aImage 1Image Image1 LogoColor logoSymbol logoIcon ImageImage'''.split()
split = unique(n.split('/')[-1] for n in split)
actool('split', [catalog('split', split, [n for n in split])])
actool('split-spaces', [catalog('split-spaces', [n + '/x' for n in split if 'mage' not in n], [], split)])

# Which parts the file has.
small = dict(images=['logo', 'Space/x', 'red'], colors=['brand', 'red', 'Space/tint'], namespaces=['Space', 'Empty'])
actool('empty', [catalog('empty')], options=EXTENSIONS)
actool('images-only', [catalog('images-only', ['logo'])], options=EXTENSIONS)
actool('colors-only', [catalog('colors-only', [], ['brand'])], options=EXTENSIONS)
actool('empty-spaces', [catalog('empty-spaces', ['A/B/x'], ['C/y'], ['A', 'A/B', 'C', 'D', 'D/E'])], options=EXTENSIONS)
actool('space-clash', [catalog(
    'space-clash', ['foo', 'Bar', 'A b/x', 'a-B/y', 'A b/Z/1', 'plain/N/z', 'same'], ['Foo/c', 'Same/q'],
    ['Foo', 'A b', 'a-B', 'A b/Z', 'plain/N', 'Same', '---', '1x'], ['plain'])], options=EXTENSIONS)
main = catalog('main', **small)
second = catalog('second', ['logo', 'zeta', 'Space/x', 'Space/w', 'alpha'], ['brand', 'Space/tint2'], ['Space'])
actool('two', [main, second], options=EXTENSIONS)
actool('two-reversed', [second, main], options=EXTENSIONS)
for target in ('11.0', '13.0', '16.4', '17.0', '26.0'):
    actool('ios-' + target, [main], target, EXTENSIONS)
actool('extensions-default', [main])
actool('extensions-no', [main], options=['--generate-swift-asset-symbol-extensions', 'NO'])

# Assets some devices don't get ("thinnable"), and sets without anything for the devices.
thin = catalog('thin', ['logo', 'Space/Class'], ['brand'], ['Space', 'Pad'])
IDIOMS = {'iphone': ['iphone'], 'ipad': ['ipad'], 'both': ['iphone', 'ipad'], 'universal-ipad': ['universal', 'ipad'],
          'mac': ['mac'], 'iphone-mac': ['iphone', 'mac'], 'tv': ['tv'], 'watch': ['watch'], 'vision': ['vision'],
          'car': ['car'], 'all-idioms': ['iphone', 'ipad', 'mac', 'tv', 'watch', 'vision', 'car'], 'none': []}
def thinned(root, folder, idioms):
    for name, values in idioms.items():
        path = os.path.join(root, folder, name + '-x.imageset')
        write(os.path.join(path, 'Contents.json'),
              {"images": [{"filename": "image.png", "idiom": i} for i in values], **INFO})
        with open(os.path.join(path, 'image.png'), 'wb') as f:
            f.write(IMAGE)
        write(os.path.join(root, folder, name + '-y.colorset', 'Contents.json'),
              {"colors": [{**COLOR["colors"][0], "idiom": i} for i in values], **INFO})
thinned(thin, '', IDIOMS)
thinned(thin, 'Pad', {'ipad': ['ipad'], 'class': ['ipad']})
write(os.path.join(thin, 'nofile.imageset', 'Contents.json'), {"images": [{"idiom": "universal", "scale": "1x"}], **INFO})
write(os.path.join(thin, 'nocolor.colorset', 'Contents.json'), {"colors": [{"idiom": "universal"}], **INFO})
write(os.path.join(thin, 'red.colorset', 'Contents.json'), {"colors": [{**COLOR["colors"][0], "idiom": "ipad"}], **INFO})
DEVICES = {'iphone': [], 'both': ['--target-device', 'ipad']}
for device, options in DEVICES.items():
    actool('thin-' + device, [thin], options=EXTENSIONS + options)
actool('thin-ios17', [thin], '17.0', options=EXTENSIONS + DEVICES['both'])
actool('thin-plain', [thin], options=['--generate-swift-asset-symbol-extensions', 'NO', *DEVICES['both']])

# More names: suffixes, letters without case, other digits, names the frameworks have, inside a namespace.
more = '''AImageColor FooImageImage FooColorImage Foo-Image-1 image-color logoIMAGE LOGOImage LOGOImages fooImageBar
日本Logo 日本語1 1日本 日本-語 日本A Aア a日B ÀB Ωmega éB ÉB1 ٣a b٣ Ⅷ aⅧb c½d ʰa AΩ ΩΑ A日 日a allCases rawValue
hashValue some-all All-Color zero random shared current empty main system'''.split()
nested = ['red', 'label', 'primary', 'all', 'add', 'Class', 'Type', 'hash', 'imageTypes']
actool('more', [catalog('more', more + ['Space/' + n for n in nested], more + ['Space/' + n for n in nested], ['Space'])],
       options=EXTENSIONS)
actool('more-spaces', [catalog('more-spaces', [n + '/x' for n in more], [], more)])

# Other kinds of assets, and one name for two of them.
kinds = catalog('kinds', ['ring-symbol', 'Dup/x', 'ABC'], [], ['Dup', 'ABC'])
catalog('kinds', ['ABC/y'], [], [])
subprocess.run(['cp', '-R', os.path.join(probe, 'Probe/Assets.xcassets/ring-symbol.symbolset'), kinds], check=True)
subprocess.run(['cp', '-R', os.path.join(probe, 'Probe/Assets.xcassets/ring-symbol.symbolset'),
                os.path.join(kinds, 'Dup', 'aSymbol.symbolset')], check=True)
write(os.path.join(kinds, 'AppIcon.appiconset', 'Contents.json'),
      {"images": [{"idiom": "universal", "platform": "ios", "size": "1024x1024"}], **INFO})
write(os.path.join(kinds, 'Launch.launchimage', 'Contents.json'), {"images": [], **INFO})
write(os.path.join(kinds, 'Sprites.spriteatlas', 'Contents.json'), INFO)
write(os.path.join(kinds, 'Sprites.spriteatlas', 'hero.imageset', 'Contents.json'),
      {"images": [{"filename": "image.png", "idiom": "universal"}], **INFO})
with open(os.path.join(kinds, 'Sprites.spriteatlas', 'hero.imageset', 'image.png'), 'wb') as f:
    f.write(IMAGE)
actool('kinds', [kinds], options=EXTENSIONS)

# The spelling of the options, from Xcode's own command line.
SETTING = 'ASSETCATALOG_COMPILER_GENERATE_ASSET_SYMBOL_'
def xcodebuild(name, *settings):
    folder = os.path.join(out, name)
    os.makedirs(folder, exist_ok=True)
    result = subprocess.run(
        ['xcodebuild', 'build', '-project', 'AssetNamesProbe.xcodeproj', '-target', 'NamesKit', '-sdk', 'iphoneos',
         'CODE_SIGNING_ALLOWED=NO', 'SYMROOT=' + folder + '/build', 'OBJROOT=' + folder + '/build',
         'DERIVED_SOURCES_DIR=' + folder, *settings], cwd=probe, capture_output=True, text=True)
    with open(os.path.join(folder, 'log.txt'), 'w') as f:
        f.write(result.stdout + result.stderr)
YES = 'ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS=YES'
xcodebuild('set-swiftui', SETTING + 'FRAMEWORKS=SwiftUI', YES)
xcodebuild('set-uikit', SETTING + 'FRAMEWORKS=UIKit', YES)
xcodebuild('set-no-frameworks', SETTING + 'FRAMEWORKS=', YES)
xcodebuild('set-no-warnings', SETTING + 'WARNINGS=NO', YES)
xcodebuild('set-no-errors', SETTING + 'ERRORS=NO', YES)
xcodebuild('set-backwards-no', SETTING + 'BACKWARDS_DEPLOYMENT_SUPPORT=NO', YES)
xcodebuild('set-backwards-yes', SETTING + 'BACKWARDS_DEPLOYMENT_SUPPORT=YES', 'IPHONEOS_DEPLOYMENT_TARGET=17.0', YES)
xcodebuild('set-off', 'ASSETCATALOG_COMPILER_GENERATE_ASSET_SYMBOLS=NO')
