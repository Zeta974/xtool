#!/usr/bin/env python3
"""Writes Sources/XToolApp/Look/Octicons.swift and LanguageColors.swift from GitHub's own files.

    npm pack @primer/octicons && tar xzf primer-octicons-*.tgz
    curl -O https://raw.githubusercontent.com/github-linguist/linguist/main/lib/linguist/languages.yml
    pip install fonttools pyyaml
    Scripts/github-look.py package/build/svg languages.yml
"""
import pathlib
import re
import sys

import yaml
from fontTools.pens.recordingPen import RecordingPen
from fontTools.svgLib.path import parse_path

ICONS = """
alert broadcast browser bug check check-circle check-circle-fill chevron-down clock code copy dash device-mobile
dot-fill download file file-code file-directory file-directory-fill filter gear git-branch git-commit git-compare
git-merge git-pull-request git-pull-request-closed git-pull-request-draft image inbox info issue-closed issue-opened
kebab-horizontal key law link-external lock log mark-github markdown move-to-bottom package paintbrush pause pencil person pin
pin-slash play plus question repo repo-forked search share shield-lock skip square-fill star-fill stop sync tag
terminal tools trash triangle-right verified x-circle-fill
""".split()

svgs, languages = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
look = pathlib.Path(__file__).parent.parent / "Sources/XToolApp/Look"
look.mkdir(exist_ok=True)


def number(value):
    return f"{value:.3f}".rstrip("0").rstrip(".").replace("-0.", "-.").removeprefix("0") or "0"


def commands(name):
    pen = RecordingPen()
    svg = (svgs / f"{name}-16.svg").read_text()
    assert 'viewBox="0 0 16 16"' in svg and "transform" not in svg and "evenodd" not in svg, name
    for path in re.findall(r'<path[^>]* d="([^"]+)"', svg):
        parse_path(path, pen)
    letters = {"moveTo": "M", "lineTo": "L", "qCurveTo": "Q", "curveTo": "C", "closePath": "Z", "endPath": ""}
    out = []
    for command, points in pen.value:
        if letters[command]:
            out.append(" ".join([letters[command]] + [number(c) for point in points for c in point]))
    return " ".join(out)


def camel(name):
    first, *rest = name.split("-")
    return first + "".join(word.capitalize() for word in rest)


cases = "\n".join(f"    case {camel(name)}" for name in ICONS)
paths = "\n".join(f'        case .{camel(name)}: "{commands(name)}"' for name in ICONS)
(look / "Octicons.swift").write_text(f"""// Made by Scripts/github-look.py from GitHub's Octicons (https://github.com/primer/octicons).
// MIT License, Copyright (c) GitHub Inc.
// swiftlint:disable line_length

/// GitHub's icons, in their bold 16-point version.
enum Octicon: Hashable, CaseIterable {{
{cases}

    /// Commands and coordinates, separated by spaces, in a 16 x 16 square
    var path: String {{
        switch self {{
{paths}
        }}
    }}
}}
""")

entries = yaml.safe_load(languages.read_text())
colors = "\n".join(
    f"    {entry['color'][1:]} {name}" for name, entry in sorted(entries.items()) if "color" in entry
)
(look / "LanguageColors.swift").write_text(f'''// Made by Scripts/github-look.py from GitHub's Linguist (https://github.com/github-linguist/linguist).
// MIT License, Copyright (c) GitHub, Inc.
// swiftlint:disable type_body_length

enum LanguageColors {{
    /// The color GitHub shows a language in, as hex
    static let all: [String: String] = Dictionary(
        list.split(separator: "\\n").map {{ (String($0.dropFirst(7)), String($0.prefix(6))) }},
        uniquingKeysWith: {{ first, _ in first }}
    )

    private static let list = """
{colors}
    """
}}
''')
