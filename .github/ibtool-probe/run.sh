#!/bin/bash
# Research for xtool's storyboard compiler: compiles the fixtures' storyboards with Apple's
# ibtool, then finds and disassembles the code that writes compiled nibs (NIBArchive), to
# document how ibtool orders a nib's key table. Output goes to out/.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$GITHUB_WORKSPACE/out
mkdir -p "$out/compiled"
dev=$(xcode-select -p)
xcode=$(dirname "$(dirname "$dev")")
# 1. Compile every storyboard twice: is the output deterministic?
while IFS= read -r -d '' sb; do
  name=$(basename "$sb" .storyboard)
  for run in 1 2; do
    mkdir -p "$out/compiled/$run"
    xcrun ibtool --errors --warnings --notices --module Probe --target-device iphone --target-device ipad \
      --minimum-deployment-target 18.0 --output-format human-readable-text \
      --compile "$out/compiled/$run/$name.storyboardc" "$sb" >> "$out/ibtool.log" 2>&1
  done
done < <(find "$here/storyboards" "$GITHUB_WORKSPACE/Tests/XToolTests/Fixtures" -name '*.storyboard' -print0)
diff -r "$out/compiled/1" "$out/compiled/2" > "$out/determinism.txt" 2>&1 && echo same >> "$out/determinism.txt"
# 2. Which binaries know the nib archive keys?
{
  echo "xcode: $xcode"
  for key in IBUINibLNEVersionKey UINibEncoderEmptyKey NIBArchive; do
    echo "== $key"
    grep -rl "$key" "$xcode/Contents/SharedFrameworks" "$xcode/Contents/PlugIns" "$xcode/Contents/Frameworks" \
      "$xcode/Contents/Developer/usr" 2>/dev/null | head -50
  done
  echo "== simulator runtimes"
  xcrun simctl list runtimes 2>&1 | head -20
  ls /Library/Developer/CoreSimulator/Volumes 2>&1
  find /Library/Developer/CoreSimulator/Volumes -path '*RuntimeRoot*' -name UIKitCore -type f 2>/dev/null | head -3 \
    | while read -r f; do echo "$f"; grep -c IBUINibLNEVersionKey "$f"; done
} > "$out/binaries.txt" 2>&1
# 3. Xcode's local nib encoder (IBCocoaTouchLocalUINibEncoder, a UINibEncoder subclass).
plugin="$xcode/Contents/PlugIns/IDEInterfaceBuilderCocoaTouchIntegration.framework/Versions/A/IDEInterfaceBuilderCocoaTouchIntegration"
otool -arch x86_64 -ov "$plugin" 2>/dev/null | grep -B3 -A12 -E 'name .*(LocalUINibEncoder|LocalNibFactory)$' > "$out/classes-plugin.txt"
lldb --batch -o "target create --arch x86_64 \"$plugin\"" -o "command script import $here/dis.py" \
  > "$out/disassembly-plugin.txt" 2>&1
# 4. Replay the reference nibs' object graphs through macOS's UINibEncoder (UIFoundation).
clang -fobjc-arc -framework Foundation "$here/replay.m" -o "$out/replay"
mkdir -p "$out/replay-out"
for g in "$here"/graphs/*.json; do
  n=$(basename "$g" .json)
  "$out/replay" "$g" "$out/replay-out/$n.nib" 2>&1
  "$out/replay" "$g" "$out/replay-out/$n-conditional.nib" conditional 2>&1
done > "$out/replay.log"
# How does NSMutableSet order those keys? Print its order after each insertion.
clang -fobjc-arc -framework Foundation "$here/setorder.m" -o "$out/setorder"
for v in "$out"/replay-out/*.values.txt; do
  cut -f3 "$v" > "$v.keys"
  "$out/setorder" "$v.keys" > "${v%.values.txt}.setorder.txt" 2>&1
done
# And with many keys (table growth past what the fixtures reach).
python3 -c 'import random; r=random.Random(7); print("\n".join("UIKey%s%d" % ("".join(r.choice("ABCDEFGHabcdefgh") for _ in range(r.randrange(0, 30))), i) for i in range(700)))' \
  > "$out/synthetic-keys.txt"
"$out/setorder" "$out/synthetic-keys.txt" > "$out/synthetic.setorder.txt" 2>&1
# 5. UINibEncoder itself (shared cache: needs a running process that loaded UIFoundation).
DIS_MODULE=UIFoundation DIS_PATTERN='UINibEncoder|UINibCoderValue|UIWriteArchive|UINibArchive|UIRetainedIdentity' \
  lldb --batch -o "breakpoint set -n objc_registerClassPair" -o run -o "command script import $here/dis.py" \
  -- "$out/replay" "$here/graphs/UIViewController-01J-lp-oVM.json" /tmp/x.nib > "$out/disassembly-UIFoundation.txt" 2>&1
ls -la "$out"
