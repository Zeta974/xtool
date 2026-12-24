#!/data/data/com.termux/files/usr/bin/bash
# Make a Darwin SDK that was built on another machine usable from Termux.
#
#   On a PC:  xtool sdk build Xcode_XX.xip ./out --arch arm64
#   Copy out/darwin.xtoolsdk to the phone, then: xtool sdk install darwin.xtoolsdk
#   Then run this script once (only needed for SDKs built by an unpatched xtool).
#
# Deprecated: `xtool sdk install darwin.xtoolsdk` now does this itself. Kept for SDKs that
# were installed by an older xtool; to be removed in a later release.
set -euo pipefail
echo "note: adopt-sdk is no longer needed: \`xtool sdk install darwin.xtoolsdk\` now adapts the SDK itself." >&2
sdk="${1:-${XDG_CONFIG_HOME:-$HOME/.config}/swiftpm/swift-sdks/darwin.artifactbundle}"
[[ -d "$sdk" ]] || sdk="$HOME/.swiftpm/swift-sdks/darwin.artifactbundle"
[[ -f "$sdk/info.json" ]] || { echo "no Darwin SDK found at $sdk" >&2; exit 1; }

python3 - "$sdk/info.json" <<'PY'
import json, sys
p = sys.argv[1]
info = json.load(open(p))
for v in info["artifacts"]["darwin"]["variants"]:
    for t in ("aarch64-unknown-linux-android", "aarch64-unknown-linux-android24",
              "aarch64-unknown-linux-android28"):
        if t not in v["supportedTriples"]:
            v["supportedTriples"].append(t)
json.dump(info, open(p, "w"), indent=4)
PY

ld="$sdk/toolset/bin/ld64.lld"
if head -1 "$ld" | grep -q '^#!/bin/sh'; then
    sed -i '1s|^#!/bin/sh|#!/system/bin/sh|' "$ld"
fi
# Hide lld's "does not support linking for platform iOS" warning (printed on every link).
# Also replaces the first version of this filter, which failed links that printed only that.
python3 - "$ld" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
filt = """# lld warns "does not support linking for platform iOS" on every link; filter that line.
exec 4>&1
status=$( { { "$bin_dir/orig/ld64.lld" "$@" 2>&1 1>&4 4>&- && echo 0 >&3 || echo $? >&3; } \\
    | { grep -v 'does not support linking for platform' >&2 || true; }; } 3>&1 )
exit "$status"
"""
for marker in ("# lld warns", "exec 4>&1", 'exec "$bin_dir/orig/ld64.lld" "$@"'):
    i = s.find(marker)
    if i >= 0:
        s = s[:i] + filt
        break
open(p, "w").write(s)
PY
case "$(file -b "$sdk/toolset/bin/orig/ld64.lld" 2>/dev/null)" in
    *aarch64*|"") ;;
    *) echo "warning: toolset is not aarch64; rebuild the SDK with --arch arm64" >&2 ;;
esac
echo "SDK at $sdk is ready for Android."
