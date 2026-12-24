#!/bin/bash
# Research for xtool's storyboard compiler: compiles small probe storyboards and XIBs (one feature each) with Apple's ibtool, and replays nibs through macOS's
# UINibEncoder to document how it orders a nib's key table. Output goes to out/.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$GITHUB_WORKSPACE/out
mkdir -p "$out/compiled" "$out/log"
# 1. Compile every document as Xcode does (some twice: is the output deterministic?), and print
#    the partial Info.plist and messages. PROBE names the folders; the results of `storyboards`,
#    `controls`, `screens`, `localized`, `base` and `rest` are already known. `base` stands for those of all three with
#    texts, as the documents in a Base.lproj, whose texts can be translated (run at 4f42f2b).
compile() {
  document=$1 out=$2
  name=$(basename "${document%.*}")
  runs="1"
  # Localized documents: Xcode passes the translations of those in Base.lproj along.
  language=$(basename "$(dirname "$document")") companions=() sub=""
  if [[ $language == *.lproj ]]; then
    sub=/$language
    for strings in "$(dirname "$document")"/../*.lproj/"$name.strings"; do
      [ -e "$strings" ] && companions+=(--companion-strings-file "$(basename "$(dirname "$strings")" .lproj):$strings")
    done
  fi
  case "$name" in *-plain|M0*|P2*|LaunchScreen|Splash|Brand) runs="1 2" ;; esac
  for run in $runs; do
    mkdir -p "$out/compiled/$run$sub"
    # ibtool sometimes fails for no reason of the document's; try up to 2 times.
    for attempt in 1 2; do
      echo "== $name run $run attempt $attempt"
      result=(--compilation-directory "$out/compiled/$run$sub")
      [[ -n $sub && $document == *.xib ]] && result=(--compile "$out/compiled/$run$sub/$name.nib")
      xcrun ibtool --errors --warnings --notices --module Probe \
        --output-partial-info-plist "$out/compiled/$run$sub/$name-SBPartialInfo.plist" --auto-activate-custom-fonts \
        --target-device iphone --target-device ipad --minimum-deployment-target 18.0 \
        ${companions[@]+"${companions[@]}"} --output-format human-readable-text "$document" "${result[@]}" 2>&1
      echo "-- exit $?"
      [ -e "$out/compiled/$run$sub/$name.storyboardc" ] || [ -e "$out/compiled/$run$sub/$name.nib" ] && break
    done
  done > "$out/log/$name.txt"
}
export -f compile
for folder in ${PROBE:-last}; do
  if [ "$folder" = base ]; then
    base=${RUNNER_TEMP:-/tmp}/base/Base.lproj
    mkdir -p "$base"
    grep -lE ' (title|text|placeholder|prompt|label|content|headerTitle|badgeValue)="|<string' \
      "$here"/{controls,screens,localized/Base.lproj}/*.{storyboard,xib} | grep -v /LO- | xargs -I {} cp {} "$base"
    find "$base" -type f -print0
    continue
  fi
  find "$here/$folder" \( -name '*.storyboard' -o -name '*.xib' \) -print0
done | xargs -0 -P 3 -I {} bash -c 'compile "$1" "$2"' _ {} "$out"
# Then Xcode links the storyboards into the app.
if compgen -G "$out/compiled/1/*.lproj" > /dev/null; then
  mkdir -p "$out/linked"
  xcrun ibtool --errors --warnings --notices --module Probe --target-device iphone --target-device ipad \
    --minimum-deployment-target 18.0 --output-format human-readable-text --link "$out/linked" \
    "$out"/compiled/1/*.lproj/*.storyboardc > "$out/link.log" 2>&1
fi
cat "$out"/log/*.txt > "$out/ibtool.log"
[ -n "$(ls "$out/compiled")" ] || { echo "ibtool compiled nothing"; exit 1; }
for c in "$out"/compiled/2/*; do
  cmp -s "$c" "$out/compiled/1/$(basename "$c")" 2>/dev/null || diff -r "$c" "$out/compiled/1/$(basename "$c")"
done > "$out/determinism.txt" 2>&1 && echo same >> "$out/determinism.txt"
# 2. Replay the reference nibs' object graphs through macOS's UINibEncoder (UIFoundation).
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
# 3. Measure text in a simulator, where ibtool lays out text views.
if xcrun --sdk iphonesimulator clang -fobjc-arc -target "$(uname -m)-apple-ios18.0-simulator" -framework UIKit -framework Foundation "$here/widths.m" -o "$out/widths"; then
  device=$(xcrun simctl list devices available | grep -m 1 -E '^ +iPhone' | grep -oE '[0-9A-F-]{36}')
  xcrun simctl boot "$device"
  perl -e 'alarm 600; exec @ARGV' xcrun simctl bootstatus "$device" -b > /dev/null
  perl -e 'alarm 600; exec @ARGV' xcrun simctl spawn "$device" "$out/widths" > "$out/widths.txt" 2> "$out/widths.log"
  xcrun simctl shutdown "$device"
  wc -l "$out/widths.txt"
fi
ls -la "$out"
