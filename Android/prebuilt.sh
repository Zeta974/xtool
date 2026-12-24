#!/usr/bin/env bash
# Reuse a component that an earlier CI run built (on any branch), or build it and store it.
#
# GitHub's actions/cache is scoped to one branch, so every new PR branch used to rebuild
# everything (27 min). Components that change rarely (the SwiftBuild helper, the Rust
# libraries, usbmuxd) are instead stored as assets of the "android-prebuilt" release, named
# <name>-<key>.tar.gz, where <key> hashes everything the component is built from.
#
# usage: prebuilt.sh <name> <outdir> [--input <file-or-dir>]... [--salt <text>]... -- <build command...>
#   The build command must put the component in <outdir> (which starts empty).
#   Outside GitHub Actions (or without GH_TOKEN) the build command just runs.
#   PREBUILT_KEY_ONLY=1 prints the key and exits.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
name="${1:?usage: $0 <name> <outdir> [--input path]... [--salt text]... -- <command...>}"
out_dir="${2:?}"
shift 2
inputs=()
salts=()
while (( $# )); do
    case "$1" in
        --input) inputs+=("$2"); shift 2 ;;
        --salt) salts+=("$2"); shift 2 ;;
        --) shift; break ;;
        *) echo "prebuilt.sh: unexpected argument $1" >&2; exit 2 ;;
    esac
done
(( $# )) || { echo "prebuilt.sh: missing build command" >&2; exit 2; }

# Key: contents of every input file (paths relative to the checkout, sorted), plus the salts.
key="$(
    cd "$root"
    {
        for s in "${salts[@]}"; do echo "salt $s"; done
        for input in "${inputs[@]}"; do
            if [[ -d "$input" ]]; then
                find "$input" -type f -not -path '*/.build/*' -not -name '.DS_Store'
            elif [[ -e "$input" ]]; then
                echo "$input"
            else
                echo "missing $input"
            fi
        done | LC_ALL=C sort -u | while IFS= read -r f; do
            if [[ "$f" == missing\ * ]]; then echo "$f"; else echo "$f $(sha256sum < "$f" | cut -c1-64)"; fi
        done
    } | sha256sum | cut -c1-16
)"
if [[ -n "${PREBUILT_KEY_ONLY:-}" ]]; then
    echo "$key"
    exit 0
fi

asset="$name-$key.tar.gz"
release=android-prebuilt
repo="${GITHUB_REPOSITORY:-}"
use_store=
[[ -n "${GITHUB_ACTIONS:-}" && -n "${GH_TOKEN:-}" && -n "$repo" ]] && use_store=1

rm -rf "$out_dir"
mkdir -p "$out_dir"
out_dir="$(cd "$out_dir" && pwd)"
note() { [[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::notice title=prebuilt::$1" || echo "$1"; }

if [[ -n "$use_store" ]]; then
    tmp="$(mktemp -d)"
    if gh release download "$release" -R "$repo" -p "$asset" -D "$tmp" 2>/dev/null; then
        tar -xzf "$tmp/$asset" -C "$out_dir"
        rm -rf "$tmp"
        note "$name: reused $asset"
        exit 0
    fi
    rm -rf "$tmp"
fi

t0=$SECONDS
"$@"
note "$name: built in $((SECONDS - t0))s ($asset)"

if [[ -n "$use_store" ]]; then
    tmp="$(mktemp -d)"
    tar -czf "$tmp/$asset" -C "$out_dir" .
    gh release view "$release" -R "$repo" >/dev/null 2>&1 \
        || gh release create "$release" -R "$repo" --prerelease --latest=false \
            --target "${GITHUB_SHA:-HEAD}" --title "Prebuilt parts of xtool for Android (CI cache)" \
            --notes "Parts that Android CI reuses across branches (Android/prebuilt.sh). Not for installing." \
        || true
    # Storing is an optimization: a failed upload must not fail the build.
    if gh release upload "$release" -R "$repo" "$tmp/$asset" --clobber; then
        # Keep the newest 4 builds of each component.
        gh release view "$release" -R "$repo" --json assets \
            --jq ".assets | map(select(.name | startswith(\"$name-\"))) | sort_by(.createdAt) | reverse | .[4:] | .[].name" \
            | while IFS= read -r old; do
                [[ -n "$old" ]] && gh release delete-asset "$release" "$old" -R "$repo" --yes || true
            done
    else
        echo "warning: could not store $asset" >&2
    fi
    rm -rf "$tmp"
fi
