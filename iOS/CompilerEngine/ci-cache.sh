#!/usr/bin/env bash
# Keeps a build on GitHub's Macs from compiling everything again: hours instead of 20 minutes.
# GitHub deletes its own caches after a week and hides them from other branches, so what ccache
# kept is also an asset of the release compiler-engine-cache.
#
#   ci-cache.sh restore   gets it from the release, unless GitHub's cache was there
#   ci-cache.sh compile   runs `build.sh build`; stops when it turns out to start from zero
#   ci-cache.sh save      puts it in the release
#
# To compile everything on purpose, e.g. for a new Swift, write from_scratch=<version> in the
# versions file. It only counts for that version.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=versions.env
source "${XTOOL_COMPILER_VERSIONS:-versions.env}"

release=compiler-engine-cache
asset=ccache-$(basename "${XTOOL_COMPILER_VERSIONS:-versions.env}" .env).tar
# After this many seconds the next job has to go on.
limit=${XTOOL_COMPILE_LIMIT:-18000}
# This many files show whether the others can be reused.
sample=${XTOOL_COMPILE_SAMPLE:-300}

allowed() { [[ "${from_scratch:-}" == "$version" ]]; }

refuse() { # <what's wrong>
    echo "::error title=Compiler engine::$1 This build would take hours. If that's intended," \
        "write from_scratch=$version in ${XTOOL_COMPILER_VERSIONS:-versions.env}."
    exit 1
}

restore() {
    if [[ ! -d "$CCACHE_DIR" ]]; then
        if gh release download "$release" --repo "$GITHUB_REPOSITORY" --pattern "$asset" --dir "$RUNNER_TEMP"; then
            mkdir -p "$CCACHE_DIR"
            tar -xf "$RUNNER_TEMP/$asset" -C "$CCACHE_DIR"
        elif ! allowed; then
            refuse "Nothing is left of earlier builds."
        fi
    fi
    # The numbers from here on are this build's.
    ccache --zero-stats > /dev/null
}

save() {
    [[ -d "$CCACHE_DIR" ]] || { echo "Nothing to save."; return; }
    tar -cf "$RUNNER_TEMP/$asset" -C "$CCACHE_DIR" .
    if ! gh release view "$release" --repo "$GITHUB_REPOSITORY" > /dev/null 2>&1; then
        gh release create "$release" --prerelease --repo "$GITHUB_REPOSITORY" \
            --title "Compiler engine: saved work" \
            --notes "What ccache kept of the last builds of iOS/CompilerEngine. They take hours without it." \
            || true # Another job was faster.
    fi
    # A lost answer makes gh send it again, and then it says that the file is there already.
    gh release upload "$release" "$RUNNER_TEMP/$asset" --clobber --repo "$GITHUB_REPOSITORY" \
        || gh release upload "$release" "$RUNNER_TEMP/$asset" --clobber --repo "$GITHUB_REPOSITORY" \
        || echo "::warning title=Compiler engine::Couldn't keep what was compiled in the release."
}

count() { # <counters...>
    ccache --print-stats | awk -v names="$*" \
        'BEGIN { split(names, list, " "); for (i in list) wanted[list[i]] } $1 in wanted { sum += $2 } END { print sum + 0 }'
}

stop() { # <process group>
    kill -INT -- "-$1" 2> /dev/null || true
    wait "$1" || true
}

compile() {
    # In a process group of its own, so that everything in it can be stopped.
    set -m
    ./build.sh build &
    local build=$! checked=no hits misses
    set +m
    while kill -0 "$build" 2> /dev/null; do
        sleep "${XTOOL_COMPILE_POLL:-20}"
        if (( SECONDS >= limit )); then
            stop "$build"
            echo "Out of time; the next job goes on."
            return
        fi
        [[ $checked = no ]] || continue
        hits=$(count direct_cache_hit preprocessed_cache_hit)
        misses=$(count cache_miss)
        if (( hits + misses >= sample )); then
            checked=yes
            echo "After $((SECONDS / 60)) minutes: $hits files reused, $misses compiled."
            if (( misses > hits )) && ! allowed; then
                stop "$build"
                refuse "Most files can't be reused ($hits reused, $misses compiled): did the flags or Xcode change?"
            fi
        fi
    done
    wait "$build"
    echo "finished=yes" >> "${GITHUB_OUTPUT:-/dev/null}"
}

"$1"
