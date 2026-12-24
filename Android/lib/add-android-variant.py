#!/usr/bin/env python3
"""Register the aarch64-unknown-linux-android slice in an artifact bundle's info.json."""
import json
import sys

bundle = sys.argv[1]
path = f"{bundle}/info.json"
info = json.load(open(path))
artifact = info["artifacts"]["RCodesignBinary"]
variants = [v for v in artifact["variants"]
            if not any("android" in t for t in v["supportedTriples"])]
# Keep the layout of an existing variant (header/module map paths).
template = dict(variants[0]) if variants else {}
template["path"] = "aarch64-unknown-linux-android/librcodesign_ffi.a"
template["supportedTriples"] = [
    "aarch64-unknown-linux-android",
    "aarch64-unknown-linux-android24",
    "aarch64-unknown-linux-android28",
]
variants.append(template)
artifact["variants"] = variants
json.dump(info, open(path, "w"), indent=4)
