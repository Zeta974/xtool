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
# 3. Which Mach-O binaries define a nib encoder class? Disassemble their nib writers.
find "$xcode/Contents/SharedFrameworks" "$xcode/Contents/PlugIns" "$xcode/Contents/Frameworks" \
  "$xcode/Contents/Developer/usr" -type f \( -perm -u+x -o -name '*.dylib' \) 2>/dev/null | while read -r bin; do
  file "$bin" | grep -q Mach-O || continue
  if nm -arch x86_64 "$bin" 2>/dev/null | grep -qE 'OBJC_CLASS_\$_[A-Za-z]*(NibEncoder|NIBArchive|LocalNibFactory)'; then
    echo "$bin"
  fi
done > "$out/encoder-binaries.txt"
cat "$out/encoder-binaries.txt"
while read -r bin; do
  tag=$(basename "$bin")
  nm -arch x86_64 "$bin" 2>/dev/null | grep -E 'NibEncoder|NIBArchive|LocalNib|OBJC_CLASS_' > "$out/symbols-$tag.txt"
  otool -arch x86_64 -ov "$bin" 2>/dev/null | grep -B2 -A6 -E 'name .*(NibEncoder|LocalNibFactory)' > "$out/classes-$tag.txt"
  lldb --batch -o "target create --arch x86_64 \"$bin\"" -o "command script import $here/dis.py" \
    > "$out/disassembly-$tag.txt" 2>&1
done < "$out/encoder-binaries.txt"
# 4. The simulator's UIKit (ibtool's agent encodes nibs the local encoder can't).
uikit=$(find /Library/Developer/CoreSimulator/Volumes -path '*iOS*RuntimeRoot*' -name UIKitCore -type f 2>/dev/null | head -1)
if [ -n "$uikit" ]; then
  lldb --batch -o "target create --arch x86_64 \"$uikit\"" -o "command script import $here/dis.py" \
    > "$out/disassembly-UIKitCore.txt" 2>&1
fi
ls -la "$out"
