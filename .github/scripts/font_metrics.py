#!/usr/bin/env python3
"""Writes Sources/PackLib/InterfaceBuilder/SystemFontMetrics.swift from the widths.txt files of probe runs.

Usage: font_metrics.py <widths.txt> [<widths.txt> ...]; later files add to and replace what earlier ones say.
"""
import collections
import os
import sys

UNITS = 2048
LINE = 118
widths, pairs = collections.defaultdict(dict), collections.defaultdict(dict)
for path in sys.argv[1:]:
    with open(path, encoding='utf-8', errors='replace') as file:
        for line in file:
            kind, font, *values = line.rstrip('\n').split('\t')
            if kind not in ('char', 'pair'):
                continue
            unit = UNITS / float(font.rsplit('-', 1)[1])
            table, key = (widths, int(values[0], 16)) if kind == 'char' else (pairs, (int(values[0], 16), int(values[1], 16)))
            table[font][key] = float(values[-1]) * unit

# The characters were measured in rows of the same one, so what a pair of them moves together has to come off.
for font, table in widths.items():
    kerning = pairs['bold-17' if font.startswith('bold') else 'system-17']
    if font.startswith(('system', 'bold')):
        for character in table:
            table[character] -= kerning.get((character, character), 0)

# What the system takes from other fonts, or doesn't space out for the size.
OTHERS = [0xad, 0x132, 0x133, 0x140, 0x149, 0x2014, 0x2015, 0x2017, 0x201b, 0x201f, 0x2024, 0x2025]
characters = [c for c in widths['system-17'] if c < 0x2100 and not 0x370 <= c < 0x2000 and c not in OTHERS]


def wrapped(items, indent):
    lines, line = [], ''
    for item in items:
        if len(line) + len(item) + 1 > LINE - indent:
            lines.append(line)
            line = ''
        line += (' ' if line else '') + item
    return [' ' * indent + line for line in lines + [line]]


def numbers(font):
    return '\n'.join(wrapped(['%d,' % round(widths[font][c]) for c in characters], 8))


def kerning(font):
    """A line for the characters that move the ones after them alike: `AÀ -30=ab 20=c`."""
    table = {pair: round(value) for pair, value in pairs[font].items() if round(value) and not set(pair) & {0x20, 0xa0, 0xad}}
    rows = collections.defaultdict(str)
    for first in sorted({pair[0] for pair in table}):
        moved = collections.defaultdict(str)
        for second in sorted(pair[1] for pair in table if pair[0] == first):
            moved[table[first, second]] += chr(second)
        rows[tuple('%d=%s' % item for item in sorted(moved.items()))] += chr(first)
    lines = []
    for moved, first in rows.items():
        line = wrapped([text.replace('\\', '\\\\') for text in (first, *moved)], 4)
        lines.append(' \\\n'.join(line))
    return '\n'.join(lines)


def other(name, prefix):
    """A font that doesn't change with the size; `width` stands for characters that weren't measured."""
    table = widths[name + '-17']
    usual = round(table[ord('n')])
    same = sum(round(table[c]) == usual for c in characters if c < 0x7f) > 90
    rows = '' if same else '\n%s\n        ' % '\n'.join(wrapped(['%d,' % round(table[c]) for c in characters], 12))
    return '        .init(family: "%s", width: %d, widths: [%s]),' % (prefix, usual, rows)


ranges, start = [], characters[0]
for previous, character in zip(characters, characters[1:] + [0]):
    if character != previous + 1:
        ranges.append('0x%x...0x%x' % (start, previous))
        start = character
output = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../Sources/PackLib/InterfaceBuilder/SystemFontMetrics.swift')
with open(output, 'w', encoding='utf-8') as file:
    file.write('''// Written by .github/scripts/font_metrics.py from what .github/ibtool-probe/widths.m measured in a simulator. Don't edit.

/// The widths of the system font's characters, in 1/2048 of the font size.
enum SystemFontMetrics {
    static let characters: [UInt32] = characterRanges.flatMap { Array($0) }
    private static let characterRanges: [ClosedRange<UInt32>] = [
%s
    ]

    /// At 17 points, without the space between characters that depends on the size.
    static let regular17: [Int16] = [
%s
    ]
    /// At 28 points.
    static let regular28: [Int16] = [
%s
    ]
    static let semibold17: [Int16] = [
%s
    ]
    static let semibold28: [Int16] = [
%s
    ]

    /// How much closer characters are to the ones before them: those, then `distance=characters` for each distance.
    static let regularKerning = """
%s
    """
    static let semiboldKerning = """
%s
    """
}

extension SystemFontMetrics {
    struct OtherFont {
        var family: String
        /// That of an "n".
        var width: Int16
        /// Empty if all characters have the same width.
        var widths: [Int16]
    }

    /// Fonts that look the same in all sizes, the ones with longer names first.
    static let otherFonts: [OtherFont] = [
%s
    ]
}
''' % ('\n'.join(wrapped([r + ',' for r in ranges], 8)), *map(numbers, ('system-17', 'system-28', 'bold-17', 'bold-28')),
       kerning('system-17'), kerning('bold-17'),
       '\n'.join(other(name, name.split('-')[0]) for name in (
           'HelveticaNeue', 'Helvetica', 'Arial', 'Georgia', 'AvenirNext-Regular', 'Courier', 'Menlo-Regular'))))
