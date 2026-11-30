#!/usr/bin/env python3
"""Download Termux packages (and their dependencies) and unpack them into a root.

Used when cross-compiling xtool for Android on a Linux host: unpacking into `/`
recreates /data/data/com.termux/files/usr exactly as on a phone, so pkg-config
files, include paths and the runtime library path all line up.

    sudo python3 scripts/fetch-termux-deps.py --root / libimobiledevice openssl
"""
import argparse
import os
import subprocess
import sys
import tempfile
import urllib.request

REPO = "https://packages.termux.dev/apt/termux-main"


def fetch(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=120) as r:
        return r.read()


def parse_packages(text: str) -> dict:
    pkgs = {}
    for stanza in text.split("\n\n"):
        fields = {}
        for line in stanza.splitlines():
            if ":" in line and not line.startswith(" "):
                k, v = line.split(":", 1)
                fields[k] = v.strip()
        if "Package" in fields:
            pkgs[fields["Package"]] = fields
    return pkgs


def deps_of(fields: dict) -> list:
    out = []
    for key in ("Depends", "Pre-Depends"):
        for dep in fields.get(key, "").split(","):
            dep = dep.strip()
            if not dep:
                continue
            # take the first alternative and drop version constraints
            out.append(dep.split("|")[0].split("(")[0].strip())
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--arch", default="aarch64")
    ap.add_argument("--root", required=True)
    ap.add_argument("--skip", action="append", default=[],
                    help="package to skip (with its deps), e.g. a heavy runtime-only dep")
    ap.add_argument("packages", nargs="+")
    args = ap.parse_args()

    index = fetch(f"{REPO}/dists/stable/main/binary-{args.arch}/Packages")
    pkgs = parse_packages(index.decode())

    seen, queue = set(), list(args.packages)
    while queue:
        name = queue.pop()
        if name in seen or name in args.skip:
            continue
        if name not in pkgs:
            print(f"warning: {name} not in index, skipping", file=sys.stderr)
            continue
        seen.add(name)
        queue.extend(deps_of(pkgs[name]))

    with tempfile.TemporaryDirectory() as tmp:
        for name in sorted(seen):
            fields = pkgs[name]
            url = f"{REPO}/{fields['Filename']}"
            deb = os.path.join(tmp, os.path.basename(fields["Filename"]))
            print(f"{name} {fields['Version']}", flush=True)
            with open(deb, "wb") as f:
                f.write(fetch(url))
            # Extract to a scratch dir first: extracting straight into "/" fails
            # when tar tries to set the mtime of "/" itself.
            stage = os.path.join(tmp, "stage")
            subprocess.run(["rm", "-rf", stage], check=True)
            subprocess.run(["dpkg-deb", "-x", deb, stage], check=True)
            for entry in os.listdir(stage):
                subprocess.run(["cp", "-a", "--no-preserve=ownership",
                                os.path.join(stage, entry), args.root], check=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
