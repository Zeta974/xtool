#!/usr/bin/env bash
# Compiles the library for one platform.
#
# usage: compile.sh <SDK> <target> <output> [flags...]
set -euo pipefail
# The library defines `exit` and others itself, so the compiler can't know better what they do.
xcrun --sdk "$1" clang -target "$2" -std=c17 -Os -Wall -Wextra -Werror -fno-builtin -fvisibility=hidden \
    -Wno-incompatible-library-redeclaration -Wl,-reexport-lSystem -dynamiclib \
    -install_name @rpath/XMetal.framework/XMetal \
    -I "$(dirname "$0")/include" "$(dirname "$0")/XMetal.c" -o "$3" "${@:4}"
