"""Turns the Mac programs and libraries of a folder into ones an iOS process can dlopen.
usage: convert.py <folder> <arch> <platform number: 1 macOS, 2 iOS, 7 simulator>"""
import os, struct, subprocess, sys
root, arch, platform = sys.argv[1], sys.argv[2], int(sys.argv[3])
SHIM, SYSTEM = b"@rpath/libMetalShim.dylib", b"/usr/lib/libSystem.B.dylib"
for folder, _, names in os.walk(root):
    for name in names:
        path = os.path.join(folder, name)
        if os.path.islink(path): continue
        with open(path, "rb") as f: magic = f.read(4)
        if magic == b"\xca\xfe\xba\xbe":
            if subprocess.run(["lipo", path, "-thin", arch, "-output", path]).returncode: continue
            magic = open(path, "rb").read(4)
        if magic != b"\xcf\xfa\xed\xfe": continue
        subprocess.run(["codesign", "--remove-signature", path], check=True)
        data = bytearray(open(path, "rb").read())
        kind, count, _, flags = struct.unpack_from("<4I", data, 12)
        if kind not in (2, 6, 8): continue
        if kind == 2:  # a program: load it like a plug-in
            struct.pack_into("<I", data, 12, 8)
            struct.pack_into("<I", data, 24, flags & ~0x200000)
        at, notes = 32, []
        for _ in range(count):
            command, size = struct.unpack_from("<2I", data, at)
            if command == 0x19 and data[at + 8:at + 18] == b"__PAGEZERO":
                struct.pack_into("<2Q", data, at + 24, 0x100000000 - 0x4000, 0x4000)
            elif command == 0x32:  # LC_BUILD_VERSION
                if platform != 1: struct.pack_into("<3I", data, at + 8, platform, 17 << 16, 26 << 16)
            elif command == 0x24 and platform != 1: notes.append("LC_VERSION_MIN_MACOSX")
            elif command in (0xC, 0x80000018, 0x8000001F):
                start = struct.unpack_from("<I", data, at + 8)[0]
                text = bytes(data[at + start:at + size]).rstrip(b"\0")
                new = SHIM if text == SYSTEM else text
                if platform != 1: new = new.replace(b"/Versions/A/", b"/").replace(b"/Versions/C/", b"/")
                data[at + start:at + size] = new.ljust(size - start, b"\0")
                notes.append(new.decode())
            at += size
        if arch == "x86_64" and platform != 1:  # old Mac names that iOS never had
            data = data.replace(b"$INODE64", bytes(8))
        open(path, "wb").write(data)
        signed = subprocess.run(["codesign", "-f", "-s", "-", path], capture_output=True, text=True)
        print(path, "kind", kind, notes, "" if signed.returncode == 0 else signed.stderr)
