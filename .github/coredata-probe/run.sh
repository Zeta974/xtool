#!/bin/bash
# Compile every model in models/ (and the fixtures' models) with momc, then print Core Data's
# version hashes with the bytes it hashed. Output goes to out/.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$GITHUB_WORKSPACE/out
mkdir -p "$out/compiled"
sdk=$(xcrun --sdk macosx --show-sdk-path)
models=()
while IFS= read -r -d '' m; do models+=("$m"); done < <(find "$here/models" "$GITHUB_WORKSPACE/Tests/XToolTests/Fixtures" \
  -name '*.xcdatamodeld' -not -path '*/CoreDataProbe-Xcode/*' -print0 2>/dev/null)
compiled=()
for m in "${models[@]}"; do
  name=$(basename "$(dirname "$m")")-$(basename "$m" .xcdatamodeld)
  mkdir -p "$out/compiled/$name"
  xcrun momc --sdkroot "$(xcrun --sdk iphoneos --show-sdk-path)" --iphoneos-deployment-target 18.0 \
    --module Probe "$m" "$out/compiled/$name/" 2>&1 | tee -a "$out/momc.log"
  compiled+=("$out/compiled/$name/$(basename "$m" .xcdatamodeld).momd")
done
swiftc -O "$here/probe.swift" -o "$out/probe" -sdk "$sdk"
"$out/probe" "${compiled[@]}" > "$out/hashes.txt"
lldb --batch -o "command script import $here/trace.py" -o run -- "$out/probe" "${compiled[@]}" > "$out/trace.txt" 2>&1 || true
grep -c '^HASH' "$out/trace.txt" || true
