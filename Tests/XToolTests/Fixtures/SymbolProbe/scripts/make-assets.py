# Regenerates Probe/Assets.xcassets: custom SF Symbols drawn from scratch, in the
# template format the SF Symbols app exports.
# Usage: python3 scripts/make-assets.py <SymbolProbe folder>
import json, os, sys

assets = os.path.join(sys.argv[1], 'Probe', 'Assets.xcassets')
INFO = {"author": "xcode", "version": 1}

def write_json(path, value):
    with open(path, 'w') as f:
        json.dump(value, f, indent=2)
        f.write('\n')

os.makedirs(assets, exist_ok=True)
write_json(os.path.join(assets, 'Contents.json'), {"info": INFO})

CAP = 70.459
BASELINES = {'S': 696, 'M': 1126, 'L': 1556}
SCALES = {'S': 0.783, 'M': 1.0, 'L': 1.29}
WEIGHTS = ['Ultralight', 'Thin', 'Light', 'Regular', 'Medium', 'Semibold', 'Bold', 'Heavy', 'Black']
COLUMN = {w: 560 + 297 * i for i, w in enumerate(WEIGHTS)}
# Half the thickness of the strokes for each weight.
STROKE = {w: 1.5 + 1.1 * i for i, w in enumerate(WEIGHTS)}
K = 0.5522847498

def n(v):
    return ('%.4f' % v).rstrip('0').rstrip('.')

def circle(cx, cy, r, clockwise=True):
    points = [(cx, cy - r), (cx + r, cy), (cx, cy + r), (cx - r, cy)]
    curves = [((cx + K * r, cy - r), (cx + r, cy - K * r)), ((cx + r, cy + K * r), (cx + K * r, cy + r)),
              ((cx - K * r, cy + r), (cx - r, cy + K * r)), ((cx - r, cy - K * r), (cx - K * r, cy - r))]
    if not clockwise:
        points = [points[0], points[3], points[2], points[1]]
        curves = [tuple(reversed(curves[i])) for i in (3, 2, 1, 0)]
    d = 'M%s %s' % (n(points[0][0]), n(points[0][1]))
    for i, (a, b) in enumerate(curves):
        end = points[(i + 1) % 4]
        d += 'C%s' % ' '.join(n(v) for v in (*a, *b, *end))
    return d + 'Z'

def polygon(points):
    return 'M' + 'L'.join('%s %s' % (n(x), n(y)) for x, y in points) + 'Z'

# Every shape returns its layers' paths, back to front, and its width.
def ring(scale, stroke):
    r = 44 * scale
    c = (r + 8, -CAP / 2)
    return [circle(*c, r + stroke) + circle(*c, r - stroke, clockwise=False)], 2 * r + 16

def arrow(scale, stroke):
    w, h, y = 90 * scale, 30 * scale, -CAP / 2
    return [polygon([(8, y - stroke), (8 + w - h, y - stroke), (8 + w - h, y - h), (8 + w, y),
                     (8 + w - h, y + h), (8 + w - h, y + stroke), (8, y + stroke)])], w + 16

def layers(scale, stroke):
    back, width = ring(scale, stroke)
    cx = width / 2
    bar = polygon([(cx - stroke, -CAP / 2 - 26 * scale), (cx + stroke, -CAP / 2 - 26 * scale),
                   (cx + stroke, -CAP / 2 + 4 * scale), (cx - stroke, -CAP / 2 + 4 * scale)])
    dot = circle(cx, -CAP / 2 + 20 * scale, 3 * scale + stroke)
    return [back[0], bar, dot], width

# Moves a lot between the weights, to read the weights' positions and margins precisely.
def stretch(scale, stroke):
    return [polygon([(10, -60), (10 + 100 * stroke, -60 - 20 * stroke), (10 + 100 * stroke, 5 * stroke), (10, 0)])], 100 * stroke + 20

# Every path command, absolute and relative.
def commands(scale, stroke):
    return ['M10 -60h20v20H10zm40 0l20 0 0 20-20 0zM10-30c5-10 15-10 20 0s15 10 20 0S65-40 70-30l0 10H10Z'
            'M10 -10q10 -10 20 0t20 0T70-10V0H10zM80-60a10 10 0 1 0 20 0a10 10 0 1 0-20 0z'
            'M80-30A15 8 30 0 1 105-20L80-10z'], 120

# Other elements than paths, a nested group, a transform and the even-odd rule.
def elements(scale, stroke):
    return ['<rect x="10" y="-60" width="20" height="20"/>', '<rect x="40" y="-60" width="20" height="20" rx="4"/>',
            '<circle cx="80" cy="-50" r="10"/>', '<ellipse cx="20" cy="-20" rx="10" ry="6"/>',
            '<polygon points="40,-10 60,-10 50,-30"/>',
            '<g transform="translate(70 -30) scale(0.5)"><path d="M0 0L40 0L40 40L0 40Z"/></g>',
            '<path fill-rule="evenodd" d="M100-60L130-60L130-30L100-30ZM107-53L123-53L123-37L107-37Z"/>'], 140

def template(shape, variants, version, layer_styles=None, extra_css='', margins=(0, 0)):
    css, classes = [], []
    for i, (color, rgb, level) in enumerate(layer_styles or []):
        gray = {'primary': '#212121', 'secondary': '#6D6D6D', 'tertiary': '#A9A9A9'}[level]
        css.append('.monochrome-%d {fill:#000000}' % i)
        css.append('.multicolor-%d:%s {fill:%s;opacity:1.0}' % (i, color, rgb))
        css.append('.hierarchical-%d:%s {fill:%s}' % (i, level, gray))
        classes.append('monochrome-%d multicolor-%d:%s hierarchical-%d:%s SFSymbolsPreviewWireframe'
                       % (i, i, color, i, level))
    if css:
        css.append('.SFSymbolsPreviewWireframe {fill:none;opacity:1.0;stroke:black;stroke-width:0.5}')
    guides, symbols = [], []
    for size, baseline in BASELINES.items():
        for name, y in (('Baseline', baseline), ('Capline', baseline - CAP)):
            guides.append('<line id="%s-%s" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" '
                          'x1="263" x2="3036" y1="%s" y2="%s"/>' % (name, size, n(y), n(y)))
    for weight, size in variants:
        paths, width = shape(SCALES[size], STROKE[weight])
        left, y = COLUMN[weight] - width / 2, BASELINES[size]
        inset_left, inset_right = margins
        for side, x in (('left', left + inset_left), ('right', left + width - inset_right)):
            guides.append('<line id="%s-margin-%s-%s" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" '
                          'x1="%s" x2="%s" y1="%s" y2="%s"/>' % (side, weight, size, n(x), n(x), n(y - 95.215), n(y + 24.121)))
        drawn = ''.join('\n   ' + d if d.startswith('<') else
                        '\n   <path%s d="%s"/>' % (' class="%s"' % classes[i] if classes else '', d)
                        for i, d in enumerate(paths))
        symbols.append('<g id="%s-%s" transform="matrix(1 0 0 1 %s %s)">%s\n  </g>' % (weight, size, n(left), n(y), drawn))
    style = ('\n <style>' + '\n'.join(css) + extra_css + '\n </style>') if css else ''
    return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
<svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="3300" height="2200">%s
 <g id="Notes">
  <rect height="2200" id="artboard" style="fill:white;opacity:1" width="3300" x="0" y="0"/>
  <text id="template-version" style="stroke:none;fill:black;font-family:sans-serif;font-size:13;text-anchor:end;" transform="matrix(1 0 0 1 3036 1933)">Template v.%s</text>
 </g>
 <g id="Guides">
  %s
 </g>
 <g id="Symbols">
  %s
 </g>
</svg>
''' % (style, version, '\n  '.join(guides), '\n  '.join(symbols))

def symbolset(name, files, properties=None):
    folder = os.path.join(assets, name + '.symbolset')
    os.makedirs(folder, exist_ok=True)
    entries = []
    for filename, svg, extra in files:
        with open(os.path.join(folder, filename), 'w') as f:
            f.write(svg)
        entries.append({"filename": filename, "idiom": "universal", **extra})
    contents = {"info": INFO, "symbols": entries}
    if properties:
        contents["properties"] = properties
    write_json(os.path.join(folder, 'Contents.json'), contents)

ALL = [(w, s) for s in 'SML' for w in WEIGHTS]
VARIABLE = [('Ultralight', 'S'), ('Regular', 'S'), ('Black', 'S')]
STYLES = [('systemBlueColor', '#007AFF', 'tertiary'), ('tintColor', '#007AFF', 'primary'),
          ('systemRedColor', '#FF3B30', 'secondary')]

# actool requires Regular-M in a template that isn't variable.
symbolset('RingRegular', [('ring.regular.svg', template(ring, [('Regular', 'M')], '2.0'), {})])
symbolset('RingScales', [('ring.scales.svg', template(ring, [('Regular', s) for s in 'SML'], '2.0'), {})])
symbolset('RingAll', [('ring.all.svg', template(ring, ALL, '2.0'), {})])
symbolset('ArrowVariable', [('arrow.variable.svg', template(arrow, VARIABLE, '3.0'), {})])
symbolset('LayersVariable', [('layers.variable.svg', template(layers, VARIABLE, '3.0', STYLES), {})])
symbolset('LayersMotion', [('layers.motion.svg', template(layers, VARIABLE, '5.0', STYLES, ''.join(
    '\n.monochrome-%d {-sfsymbols-motion-group:%d}' % (i, 1 if i == 0 else 0) for i in range(3))), {})])
symbolset('StretchVariable', [('stretch.variable.svg', template(stretch, VARIABLE, '3.0', margins=(3, 8)), {})])
symbolset('Commands', [('commands.svg', template(commands, [('Regular', 'M')], '2.0', margins=(2, 5)), {})])
symbolset('Elements', [('elements.svg', template(elements, [('Regular', 'M')], '2.0'), {})])
LAYERED = [('Regular', s) for s in 'SML']
symbolset('LayersStatic', [('layers.static.svg', template(layers, LAYERED, '3.0', STYLES), {})])
for intent in ('template', 'hierarchical', 'multicolor'):
    symbolset('Intent' + intent.capitalize(), [('intent.%s.svg' % intent, template(layers, VARIABLE, '3.0', STYLES), {})],
              {"symbol-rendering-intent": intent})
symbolset('VariableValue', [('variable.value.svg', template(layers, VARIABLE, '4.0', [
    ('custom1', '#12AB34', 'primary'), ('white', '#FFFFFF', 'primary'), ('systemRedColor', '#FF3B30', 'secondary')], ''.join(
    '\n.monochrome-%d {-sfsymbols-variable-value-threshold:%s;opacity:0.5}' % (i, t) for i, t in enumerate(('0', '0.34', '0.68')))), {})])
symbolset('Directions', [
    ('direction.left.svg', template(arrow, VARIABLE, '3.0'), {"language-direction": "left-to-right"}),
    ('direction.right.svg', template(ring, VARIABLE, '3.0'), {"language-direction": "right-to-left"})])

# One kind of element each, and none touching the baseline, to read their bounds.
for name, drawn in (
    ('Rect', '<rect x="10" y="-60" width="20" height="30" rx="4"/>'),
    ('Ellipse', '<ellipse cx="20" cy="-40" rx="10" ry="6"/>'),
    ('Polygon', '<polygon points="10,-20 40,-20 20,-50"/>'),
    ('Group', '<g transform="translate(70 -30) scale(0.5)"><path d="M0 0L40 0L40 40L0 40Z"/></g>'),
    ('Curve', '<path d="M10-20C10-60 50-60 50-20C40-10 20-10 10-20Z"/>')):
    symbolset('Shape' + name, [('shape.%s.svg' % name.lower(),
                                template(lambda scale, stroke, d=drawn: ([d], 60), [('Regular', 'M')], '2.0'), {})])

# Layers with corners at their edges, drawn as a wireframe and without it.
def corners(scale, stroke):
    return ['M10-10L50-10L20-60Z', 'M60-20L70-50L80-20L70-25Z'], 90

symbolset('CornersWireframe', [('corners.wireframe.svg', template(corners, [('Regular', 'M')], '3.0', STYLES[:2]), {})])
symbolset('CornersPlain', [('corners.plain.svg', template(corners, [('Regular', 'M')], '3.0', STYLES[:2])
                            .replace(' SFSymbolsPreviewWireframe"', '"'), {})])
