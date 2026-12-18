# Prints AssetKit's SystemColors table (Vendor/AssetKit/Sources/AssetKit/Rendition/
# SystemColors.swift) from `assetutil --info` of the Assets.car that Xcode builds for
# Tests/XToolTests/Fixtures/SystemColorProbe (release xcode-ref-systemcolorprobe-*, assetutil-Assets.car.json): the
# colorspace and components actool stores for each system color, per appearance.
# Usage: python3 system-colors-from-assetutil.py assetutil-Assets.car.json
import json, struct, sys

SPACES = {"srgb": 1, "gray gamma 22": 2, "p3": 3, "extended srgb": 4,
          "extended linear srgb": 5, "extended gray": 6}
SLOTS = {None: "any", "UIAppearanceDark": "dark", "UIAppearanceHighContrastAny": "highContrast",
         "UIAppearanceHighContrastDark": "darkHighContrast"}

def literal(x):
    """Shortest decimal that reads back as the same 32-bit float."""
    f = struct.unpack('<f', struct.pack('<f', x))[0]
    assert f == x, f'{x} is not a widened float'
    if f == int(f):
        return str(int(f))
    for digits in range(1, 10):
        s = '%.*g' % (digits, f)
        if struct.unpack('<f', struct.pack('<f', float(s)))[0] == f:
            return s
    raise ValueError(x)

table = {}
for e in json.load(open(sys.argv[1])):
    if e.get("AssetType") != "Color" or not e.get("Name", "").startswith("Sys_"):
        continue
    name = e["System Color Name"]
    assert e["Name"] == "Sys_" + name
    table.setdefault(name, {})[SLOTS[e.get("Appearance")]] = (SPACES[e["Colorspace"]], e["Color components"])

# What actool stores for a name it doesn't know (it warns "Unable to find iOS system
# color named"); SystemColors.unknown, not part of the table.
UNKNOWN = (1, [0.567, 0.464, 1, 1])

for name in sorted(table, key=str.lower):
    slots = table[name]
    if all(v == UNKNOWN for v in slots.values()):
        continue
    parts = []
    for slot in ("any", "dark", "highContrast", "darkHighContrast"):
        space, comps = slots[slot]
        parts.append(f'c({space}, [{", ".join(literal(c) for c in comps)}])')
    print(f'        "{name}": V(' + ', '.join(parts) + '),')
