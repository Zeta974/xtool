#!/bin/bash
# How Apple packs the Metal toolchain: what an iPhone app would have to read.
mkdir -p out
export DEVELOPER_DIR=/Applications/Xcode_26.3.app/Contents/Developer
image=$(ls /System/Library/AssetsV2/com_apple_MobileAsset_MetalToolchain/058e*.asset/AssetData/Restore/*.dmg)
hdiutil imageinfo "$image" | head -80
xxd "$image" | head -4; tail -c 512 "$image" | xxd | head -40
hdiutil attach -nobrowse -readonly -mountpoint /tmp/metal "$image"
diskutil info /tmp/metal; diskutil apfs list | head -60; df -h /tmp/metal
top=$(cd /tmp/metal/Metal.xctoolchain/usr/metal/current && pwd -P)
ls -lO@ "$top/bin/metal" "$top/bin/air-lld" "$top/lib/clang"/*/include/metal/metal_types; du -sh "$top/bin" "$top/lib"
raw=$(diskutil info /tmp/metal | awk -F': *' '/Device Node/{print $2}'); echo "$raw"
for f in "$top/bin/metal" "$top/bin/air-lld"; do echo "$f"; python3 - "$f" <<'P'
import fcntl, os, struct, sys
# where the file sits in the volume: F_LOG2PHYS_EXT
f = os.open(sys.argv[1], os.O_RDONLY); size = os.fstat(f).st_size; at = 0; n = 0
while at < size and n < 40:
    r = fcntl.fcntl(f, 65, struct.pack("=Iqq", 0, size - at, at)); _, length, where = struct.unpack("=Iqq", r)
    print(at, length, where); at += max(length, 4096); n += 1
P
done
file -s /tmp/metal
