# Vendored AssetKit

This is [xtool-org/AssetKit](https://github.com/xtool-org/AssetKit), an open-source
`.xcassets` → `Assets.car` compiler, vendored so that xtool can compile asset catalogs
on Linux and Android without Apple's `actool`.

Base: `main` at e763558 (tag 1.0.0 + CI bump), with these open upstream pull requests merged:

| PR | What it fixes |
| -- | -- |
| [#2](https://github.com/xtool-org/AssetKit/pull/2) | Single-size (Xcode 14+) app icons |
| [#6](https://github.com/xtool-org/AssetKit/pull/6) | Transparent pixels drawn black on device; 32-byte row padding; BOM key layout |
| [#8](https://github.com/xtool-org/AssetKit/pull/8) | `provides-namespace` folder prefixes (`Image("Folder/name")`), named colors resolvable by CoreUI, appearance/gamut keys |

Local change (xtool): `Package.swift` declares iOS 17 (as xtool does), so the in-process
iOS build of xtool can link it; its PNG dependency needs iOS 13 or later. `RsvgConvertRasterizer` starts a process, so on iOS
the default rasterizer (`defaultSVGRasterizer()`) reports SVG sources as unsupported.

Local change (xtool): bitmap images without a `scale` ("single scale") are keyed as 1x
instead of 0, as actool does; CoreUI never finds a bitmap stored at scale 0
(`RenditionKey.bitmapScale`). Found with an app's single-scale images on iOS 27.

Local change (xtool): image sets' "Render As" (`template-rendering-intent`) is written
in bits 3...5 of the CSI header's renditionFlags as actool does (0x10 default, 0x08
template), so iOS tints template images. Found with an app's logos; checked against
the ColorProbe Xcode reference.

Local change (xtool): app icons follow Xcode 26.6 (checked against the AppIconProbe
reference: `Assets.car` entries byte-identical for sRGB, gray and transparent icons).
Loose PNGs are written by `AppleIconPNG` (CgBI + iDOT, through the `CDeflate` shim over
zlib) and downscaled by `PNGResizer` like Xcode; gray bitmaps are stored as `GA8 `.

Local change (xtool): `AssetSymbolGenerator` writes the files Xcode generates for a target's
assets (`GeneratedAssetSymbols.swift`, `.h` and `-Index.plist`; `Image(.logo)`). The naming
rules and texts come from actool's answers to the AssetNamesProbe fixture's
`scripts/xcode-extra.py`: byte-identical for all of its catalogs, except that actool
shuffles assets with one name in different folders in the header.

Local change (xtool): images are compressed with `Deepmap2` like Xcode's, no longer with
LZFSE (app icons still are, as in Xcode). The file layout was read with carfile-go's
decoder (MIT, https://github.com/devcxm/carfile-go); 62 of the 64 images of an app come out with
Xcode's bytes. Not worked out: the order of palette colors whose bytes xor to the same
value (right for images with a handful of colors), and how images over 4 MB are cut.

Local change (xtool): dark and tinted versions of single-size icons, alternate icons and
loose icon choices (`AppIconSelection`; actool's `--alternate-app-icon`,
`--include-all-app-icons`, `--standalone-icon-behavior`). Checked against the
IconVariantsProbe reference: Info.plist keys, rendition keys and rendition bytes are Xcode's.

Ported by hand from upstream `main` (21b630e): other idioms' entries and other platforms'
asset folders skipped, color entries without a color dropped, entries thinned for the
target devices. Not taken: errors located at the asset (bc6ad60; xtool's
`AssetCatalogBuilder` already names the asset); HEIF images (9e869a0) and EXIF orientation
(9acfdf5), which xtool has in its own way, below.

Local change (xtool): photos follow Xcode 26.6, checked against the PhotoProbe reference
(109 of its 125 catalogs with one or more photos are byte-identical). `ImageOrientation` reads
the EXIF orientation of PNG, JPEG and HEIC files; sliced photos keep their slices in the
metadata. `HEICSource` writes the file in ImageIO's container (`HEIFWriter`; a file with parts
it doesn't know stays as it is) and a dithered RGB555 bitmap (`FiveBitPixels`) from the values
of an `HEVCDecoder` (libde265's `dec265`). Left out: the JPEG copy Xcode makes of see-through
photos, and the EXIF and XMP that ImageIO derives from each other in camera photos.

The only conflict (`MLECBody.swift`: both #6 and #8 fix the alpha flag) was resolved with
#6's version, which was verified on an iPhone.

Once these land upstream, replace this directory with a regular package dependency:
`.package(url: "https://github.com/xtool-org/AssetKit", ...)`.

Local change (xtool): `Sources/AssetKit/ACTool` comes from upstream tag 1.2.0 (9947a90),
so SwiftBuild's `actool` invocations can be emulated
(`xtool dev build --swiftbuild`). `ACTool.compiler` is injectable (upstream compiles with
`XCAssetCompiler` directly): xtool passes PackLib's `AssetCatalogBuilder`. Asset symbols come
from xtool's own `AssetSymbolGenerator`, not upstream's.

Local change (xtool): image and symbol sets, and the compression of their renditions, are
processed on all cores (`Array.parallelMap`, which keeps the order, so `Assets.car` is
byte-identical to the serial version). `CARWriter.write()` is therefore `async`.
