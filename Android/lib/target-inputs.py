#!/usr/bin/env python3
"""Print the source directories a product of this package is built from.

Reads `swift package dump-package` JSON on stdin and prints, one per line and relative to
the package root, the directories of the product's local targets (transitively) and of the
local (path) packages it uses. Remote packages are covered by Package.resolved.

usage: swift package dump-package | target-inputs.py <product> <package-root>
"""
import json
import os
import sys

product_name, root = sys.argv[1], os.path.realpath(sys.argv[2])
manifest = json.load(sys.stdin)
targets = {t["name"]: t for t in manifest["targets"]}
local_packages = {}
for dep in manifest["dependencies"]:
    for fs in dep.get("fileSystem", []):
        local_packages[fs["identity"].lower()] = fs["path"]

product = next(p for p in manifest["products"] if p["name"] == product_name)
paths = set()
pending = list(product["targets"])
seen = set()
while pending:
    name = pending.pop()
    if name in seen:
        continue
    seen.add(name)
    target = targets[name]
    default = "Tests" if target["type"] == "test" else "Sources"
    paths.add(target.get("path") or f"{default}/{name}")
    for dep in target["dependencies"]:
        if "byName" in dep or "target" in dep:
            dep_name = (dep.get("byName") or dep.get("target"))[0]
            if dep_name in targets:
                pending.append(dep_name)
        elif "product" in dep:
            package = (dep["product"][1] or "").lower()
            if package in local_packages:
                path = local_packages[package]
                # dump-package may print paths from another mount (e.g. a container)
                marker = path.rfind("/Vendor/")
                paths.add(os.path.relpath(path, root) if path.startswith(root) or marker < 0
                          else path[marker + 1:])

for path in sorted(paths):
    print(path)
