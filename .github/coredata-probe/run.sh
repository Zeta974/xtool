#!/bin/bash
# Compile every model in models/ (and the fixtures' models) with momc, then print Core Data's
# version hashes with the bytes it hashed. Output goes to out/.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$GITHUB_WORKSPACE/out
mkdir -p "$out/compiled"
sdk=$(xcrun --sdk macosx --show-sdk-path)
iphoneos=$(xcrun --sdk iphoneos --show-sdk-path)
mkdir -p "$out/generated"
python3 "$here/generate.py" "$here/models" "$out/generated"
# The lookup tables Core Data builds for lists of keys (part of the .omo).
clang -fno-objc-arc -framework CoreData -framework Foundation "$here/known-keys.m" -o "$out/known-keys"
"$out/known-keys" "$out/generated/keysets.json" > "$out/known-keys.json" 2> "$out/known-keys.txt" || true
models=()
while IFS= read -r -d '' m; do models+=("$m"); done < <(find "$here/models" "$out/generated/models" "$GITHUB_WORKSPACE/Tests/XToolTests/Fixtures" \
  -name '*.xcdatamodeld' -not -path '*/CoreDataProbe-Xcode/*' -print0 2>/dev/null)
compiled=()
for m in "${models[@]}"; do
  name=$(basename "$(dirname "$m")")-$(basename "$m" .xcdatamodeld)
  mkdir -p "$out/compiled/$name"
  echo "== $name" >> "$out/momc.log"
  xcrun momc --sdkroot "$iphoneos" --iphoneos-deployment-target 18.0 \
    --module Probe "$m" "$out/compiled/$name/" >> "$out/momc.log" 2>&1 || echo "FAILED $name" | tee -a "$out/momc.log"
  compiled+=("$out/compiled/$name/$(basename "$m" .xcdatamodeld).momd")
done
# Is the .omo deterministic? Compile one model again and compare.
m="$here/models/TwoVersions/Model.xcdatamodeld"
mkdir -p "$out/again"
xcrun momc --sdkroot "$(xcrun --sdk iphoneos --show-sdk-path)" --iphoneos-deployment-target 18.0 \
  --module Other "$m" "$out/again/" > /dev/null 2>&1 || true
cmp "$out/again/Model.momd/Model 2.omo" "$out/compiled/TwoVersions-Model/Model.momd/Model 2.omo" \
  > "$out/again/cmp.txt" 2>&1 && echo same >> "$out/again/cmp.txt" || true
swiftc -O "$here/probe.swift" -o "$out/probe" -sdk "$sdk"
"$out/probe" "${compiled[@]}" > "$out/hashes.txt"
traced=()
for c in "${compiled[@]}"; do [[ $c == */GRandom* || $c == */GPredicate* ]] || traced+=("$c"); done
lldb --batch -o "command script import $here/trace.py" -o run -- "$out/probe" "${traced[@]}" > "$out/trace.txt" 2>&1 || true
grep -c '^HASH' "$out/trace.txt" || true
# Which Core Data / momc functions read and write the optimized model (.omo)?
{
  lldb --batch -o "breakpoint set -n main" -o run -o "command script import $here/dis.py" -- "$out/probe" 2>&1
  echo "== momc"
  momc=$(xcrun -f momc)
  echo "$momc"
  otool -L "$momc" 2>&1 | head -40
} > "$out/omo-disassembly.txt" 2>&1 || true
# The names of the XML attributes momc reads.
{
  momc=$(xcrun -f momc)
  for f in "$momc" $(otool -L "$momc" | awk '/@rpath|Xcode/ {print $1}'); do
    for path in "$f" "$(xcode-select -p)/../SharedFrameworks/${f#@rpath/}" "$(xcode-select -p)/../Frameworks/${f#@rpath/}" \
      "$(xcode-select -p)/../PlugIns/${f#@rpath/}"; do
      [ -f "$path" ] && echo "== $path" && strings -a "$path" | grep -E '^[A-Za-z_:. %@-]{4,80}$'
    done
  done
} > "$out/momc-strings.txt" 2>&1 || true
# Core Data's own debug output for the optimized model layout (an override it reads at startup).
{
  defaults write -g com.apple.CoreData.OptimizedModelLayoutDebug -int 9
  for m in TwoVersions OmoDefault; do
    echo "=== momc $m"
    mkdir -p "$out/debug/$m"
    xcrun momc --sdkroot "$(xcrun --sdk iphoneos --show-sdk-path)" --iphoneos-deployment-target 18.0 \
      --module Probe "$here/models/$m/Model.xcdatamodeld" "$out/debug/$m/" 2>&1
    echo "=== load $m"
    "$out/probe" "$out/debug/$m/Model.momd" 2>&1
  done
  defaults delete -g com.apple.CoreData.OptimizedModelLayoutDebug
  echo "=== unified log"
  log show --last 5m --style compact --predicate 'subsystem BEGINSWITH "com.apple.coredata" OR process == "momc"' 2>&1 | tail -3000
} > "$out/omo-debug.txt" 2>&1 || true
