#!/usr/bin/env python3
"""Writes the fifth round of probe documents to last/: questions that the results of rest/ raised."""
import os

import generate_controls as probe
from generate_controls import *  # noqa: F403
from generate_screens import *  # noqa: F403
from generate_rest import CONSTRAINTS, FONT17, LABELLED, RED, WORDS, varied

probe.OUTPUT = os.path.join(HERE, 'last')
os.makedirs(probe.OUTPUT, exist_ok=True)
TEXTVIEW = 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill"'
PLAIN = LABELLED.replace(' usesAttributedText="YES"', '')
STYLED = TEXTVIEW + ' usesAttributedText="YES"'


def styled(name, *fragments, attributes='', inner=''):
    text = attributed('attributedText', *fragments)
    screen('ST-' + name, element('label', LABELLED.replace('lineBreakMode="tailTruncation" ', '') + (attributes or ' lineBreakMode="tailTruncation"'),
                                 text + inner + ('' if 'highlightedColor' in inner else '<nil key="highlightedColor"/>'), 'LBL-00-001')
           + element('textView', STYLED, text + TRAITS, 'TXV-00-001'))


def style(side, more='lineSpacing="3" '):
    return PARAGRAPH.replace('center', side).replace('lineSpacing="3" ', more)


# Styled texts with several parts.
NSCOLOR = '<color key="NSColor" systemColor="system%sColor"/>'
styled('fonts', ('Big ', NSFONT % 30), ('small', NSFONT % 12))
styled('fontsReversed', ('Small ', NSFONT % 12), ('big', NSFONT % 30))
styled('colors', ('Red ', NSCOLOR % 'Red' + NSFONT % 17), ('green', NSCOLOR % 'Green' + NSFONT % 17))
styled('colorFirst', ('Red ', NSCOLOR % 'Red' + NSFONT % 17), ('none', NSFONT % 17))
styled('three', ('A', NSFONT % 17), ('B', NSFONT % 20), ('C', NSFONT % 17))
styled('sides', ('One\n', NSFONT % 17 + style('center')), ('Two', NSFONT % 17 + style('right')))
styled('lines', ('One\nTwo\n\nThree', NSFONT % 17 + style('left')), attributes=' lineBreakMode="tailTruncation" numberOfLines="0"')
styled('wrap', ('Hi ', NSFONT % 17 + style('left')), ('there', NSFONT % 20 + style('left')), attributes=' lineBreakMode="wordWrap" numberOfLines="0"')
styled('clip', ('Hi', NSFONT % 17 + style('left')), attributes=' lineBreakMode="clip"')
styled('shadow', ('Hi', NSFONT % 17), inner=RED % 'shadowColor' + '<size key="shadowOffset" width="2" height="3"/>')
styled('shadowTwo', ('Hi ', NSFONT % 17), ('you', NSFONT % 20), inner=RED % 'shadowColor' + '<size key="shadowOffset" width="2" height="3"/>')
styled('offsetTwo', ('Hi ', NSFONT % 17), ('you', NSFONT % 20), inner='<size key="shadowOffset" width="2" height="3"/>')
styled('spacing', ('Hi', NSFONT % 17 + style('left', 'lineSpacing="3" paragraphSpacing="4" paragraphSpacingBefore="5" lineHeightMultiple="1.5" minimumLineHeight="6" maximumLineHeight="70" firstLineHeadIndent="8" headIndent="9" tailIndent="10" ')))
styled('truncating', ('Hi', NSFONT % 17 + style('left').replace('wordWrapping', 'truncatingTail')))
styled('direction', ('Hi', NSFONT % 17 + style('left').replace('"natural"', '"leftToRight"')))
styled('noSpacing', ('Hi', NSFONT % 17 + style('natural', '')))
styled('noFont', ('Hi', NSCOLOR % 'Red'))
styled('background', ('Hi', NSFONT % 17 + '<color key="NSBackgroundColor" systemColor="systemGreenColor"/>'))
styled('stroke', ('Hi', NSFONT % 17 + '<color key="NSStrokeColor" systemColor="systemGreenColor"/><real key="NSStrokeWidth" value="2"/><real key="NSBaselineOffset" value="3"/>'))
styled('styleFont', ('Hi', '<font key="NSFont" metaFont="message"/>'), ('you', '<font key="NSFont" metaFont="menu" size="11"/>'))
styled('systemStyles', ('Hi ', '<font key="NSFont" metaFont="systemMedium" size="17"/>'), ('you', '<font key="NSFont" metaFont="systemHeavy" size="17"/>'))
styled('string', ('A\tB  C', NSFONT % 17))
styled('highlighted', ('Hi', NSFONT % 17), inner=RED % 'highlightedColor')
styled('nilText', ('Hi', NSFONT % 17), inner='<nil key="textColor"/>')
styled('elements', ('Hi', NSFONT % 17), attributes=' lineBreakMode="tailTruncation" adjustsFontForContentSizeCategory="YES" minimumScaleFactor="0.5" textAlignment="center"')
styled('empty')
for alignment in ('left', 'center', 'natural'):
    screen('ST-outer-' + alignment, element('textView', STYLED + ' textAlignment="%s"' % alignment, attributed('attributedText', ('Hi', NSFONT % 17)) + TRAITS + FONT14 + RED % 'textColor', 'TXV-00-001'))
many('ST-editable', 'textView', STYLED + ' textAlignment="natural"', [(a, attributed('attributedText', ('Hi', NSFONT % 20)) + TRAITS) for a in ('editable="NO"', 'selectable="NO"', 'scrollEnabled="NO"')])

# Strings that a parser hands over in pieces, and strings of only spaces.
LONG = 'abcdefghi ' * 60
for name, texts in {
    'long': [LONG[:n] for n in (290, 298, 299, 300, 301, 302, 310, 600)], 'entity': ['a&amp;b', 'a &lt; b', '&#233;t&#233;', 'x&#10;y'],
    'accents': ['été', 'é' * 149, 'é' * 150, 'é' * 151, 'é' * 299, 'é' * 300, 'é' * 301, 'a' * 200 + 'é' + 'a' * 60, 'a' * 200 + 'é' + 'a' * 150], 'spaces': [' ', '\n', ' \n ', ' a ', '\na\n'],
    'lines': ['line of text\n' * n for n in (20, 23, 24, 30)],
}.items():
    many('SP-view-' + name, 'textView', TEXTVIEW, [('', '<string key="text">%s</string>' % t + FONT14 + TRAITS) for t in texts])
    many('SP-label-' + name, 'label', PLAIN + ' numberOfLines="0"', [('', '<string key="text">%s</string>' % t + FONT17) for t in texts])
    screen('SP-button-' + name, button('<state key="normal"><string key="title">%s</string></state>' % texts[-1]))
many('SP-attribute', 'label', PLAIN, [('text="%s"' % t, FONT17) for t in (LONG[:290], LONG[:310], 'a&amp;b', 'x&#10;y', ' ')])

# Orders.
SWITCH = CONTROL + ' on="YES"'
for count in (6, 10, 11, 13, 16, 20, 25, 40):
    screen('OR-many%d' % count, ''.join(element('switch', SWITCH, '', 'SWI-00-%03d' % i, rect(20, 20 + 40 * i)) for i in range(count)))
screen('OR-mixed', ''.join(element(*(('switch', SWITCH, '') if i % 3 else ('view', VIEW, BACKGROUND + RUNTIME)), 'BOX-00-%03d' % i, rect(20, 20 + 40 * i)) for i in range(9)))

# Sizes that UIKit decides.
PICKER = 'contentMode="scaleToFill" contentHorizontalAlignment="center" contentVerticalAlignment="center" minuteInterval="1" '
for mode in ('dateAndTime', 'date', 'time', 'countDownTimer', 'yearAndMonth'):
    for name, size in {'narrow': (200, 100), 'wide': (393, 200), 'tall': (330, 500)}.items():
        for number, kind in enumerate(('wheels', 'compact', 'inline')):
            screen('SZ-%s-%s-%s' % (mode, kind, name), element('datePicker', PICKER + 'datePickerMode="%s" style="%s"' % (mode, kind), '', 'DPK-00-001', rect(0, 0, *size)))
for number, attributes in enumerate(('', 'prompt="B"', 'showsScopeBar="YES"', 'showsScopeBar="YES" prompt="B"', 'translucent="NO"', 'searchBarStyle="minimal"', 'searchBarStyle="minimal" translucent="NO"',
                                     'searchBarStyle="minimal" opaque="NO"', 'searchBarStyle="prominent" placeholder="A"')):
    for name, height in {'low': 40, 'bar': 56, 'high': 120}.items():
        for titles in ('', '<scopeButtonTitles><string>A</string><string>B</string></scopeButtonTitles>'):
            screen('SZ-search%d-%s%s' % (number, name, '-titles' if titles else ''), element('searchBar', 'contentMode="redraw" ' + attributes, TRAITS + titles, 'SRC-00-001', rect(0, 0, 393, height)))
screen('SZ-pages', ''.join(element('pageControl', ALLCONTROL + 'hidesForSinglePage="%s" numberOfPages="%d" %s' % (h, n, m), '', 'PAG-00-00%d' % i, rect(0, 40 * i, 200, 30)) for i, (h, n, m) in enumerate((
    ('YES', 0, ''), ('YES', 1, ''), ('YES', 2, ''), ('YES', 2, 'hidden="YES"'), ('NO', 1, 'hidden="YES"'), ('YES', 1, 'hidden="YES"')))))
screen('SZ-activity', ''.join(element('activityIndicatorView', 'contentMode="scaleToFill" ' + a, i, 'ACT-00-10%d' % n, rect(0, 40 * n, 20, 20)) for n, (a, i) in enumerate((
    ('hidden="YES" animating="YES"', ''), ('hidden="YES" hidesWhenStopped="YES"', ''), ('hidden="YES" hidesWhenStopped="YES" animating="YES"', ''), ('hidden="YES"', ''), ('animating="YES"', RED % 'tintColor'),
    ('', RED % 'tintColor' + RED.replace('Red', 'Green') % 'color')))))

# Variations.
varied('textShown', 'label', PLAIN + ' text="In" numberOfLines="2" alpha="0.5"', FONT17,
       ('widthClass=compact', 'text="Out" numberOfLines="3" alpha="0.7" textAlignment="center" adjustsFontSizeToFit="YES"', ''))
varied('colorsAdded', 'label', PLAIN + ' text="In"', FONT17 + '<nil key="textColor"/><nil key="highlightedColor"/>', ('heightClass=compact', '', RED % 'textColor' + RED % 'highlightedColor'))
varied('colorsDefault', 'label', PLAIN + ' text="In"', '', ('heightClass=compact', '', RED % 'textColor' + FONT14))
varied('priorityShown', 'view', VIEW, BACKGROUND + CONSTRAINTS % ('<variation key="widthClass=compact" priority="700"/>', '<variation key="widthClass=compact" constant="20" priority="700"/>'))
for traits in ('userInterfaceStyle=light', 'heightClass=compact-userInterfaceStyle=dark', 'displayGamut=P3', 'widthClass=compact-displayGamut=P3', 'heightClass=regular', 'accessibilityContrast=high'):
    varied('traits-' + traits.replace('=', '-'), 'view', VIEW, BACKGROUND, (traits, '', RED % 'backgroundColor'))
varied('keys', 'view', VIEW, BACKGROUND, *(('%s=%s' % (c, v), 'hidden="YES"', '') for c in ('widthClass', 'heightClass') for v in ('regular', 'compact')),
       *(('heightClass=%s-widthClass=%s' % (h, w), 'hidden="NO"', '') for h in ('regular', 'compact') for w in ('compact', 'regular')))
varied('nested', 'view', VIEW, '<subviews>%s</subviews>' % element('view', VIEW, BACKGROUND + (CONSTRAINTS % ('<variation key="heightClass=compact" constant="20"/>', '<variation key="heightClass=compact" constant="30"/>')).replace('CON-00-00', 'CON-00-01'), 'BOX-00-002')
       + BACKGROUND + CONSTRAINTS % ('<variation key="heightClass=compact" constant="20"/>', '<variation key="heightClass=compact" constant="30"/>'), ('heightClass=compact', 'hidden="YES"', ''))
MASKED = '<subviews>%s</subviews>' % ''.join(element('view', VIEW, BACKGROUND, 'BOX-00-00%d' % i) for i in (4, 2, 3))
EXCLUDE = '<variation key="default"><mask key="subviews"><exclude reference="BOX-00-002"/><exclude reference="BOX-00-004"/></mask></variation>'
varied('masksOrder', 'view', VIEW, MASKED + BACKGROUND + EXCLUDE, *(('%s=%s' % (c, v), '', '<mask key="subviews"><include reference="BOX-00-002"/></mask>') for c, v in (
    ('widthClass', 'regular'), ('heightClass', 'regular-widthClass=compact'), ('heightClass', 'compact'))))
varied('imageOnly', 'imageView', 'contentMode="scaleToFill"', '', ('widthClass=compact', 'image="star" catalog="system"', ''), ('heightClass=compact', 'image="LaunchLogo"', ''))

# Controllers inside others in a XIB, and the rest.
xib('CO-navigation', '<navigationController id="VC0-00-001">%s<viewControllers><viewController title="A" id="VC0-00-002">%s</viewController></viewControllers></navigationController>' % (NAVBAR % ('', ''), root(number=2)))
xib('CO-tabs', '<tabBarController id="VC0-00-001">%s<viewControllers><viewController title="A" id="VC0-00-002">%s</viewController><viewController id="VC0-00-003"><tabBarItem key="tabBarItem" title="B" id="TAB-00-001"/>'
    '</viewController><navigationController id="VC0-00-004">%s<viewControllers><viewController id="VC0-00-005"/></viewControllers></navigationController></viewControllers></tabBarController>' % (
        TABBAR % '', root(number=2), (NAVBAR % ('', '')).replace('NBR', 'NBS')))
PLAINTAB = scene(controller(connections(segue('relationship', 'relationship="viewControllers"')), tag='tabBarController', view=TABBAR % ''))
storyboard('CO-tabsPlain', PLAINTAB, SECOND)
screen('CO-runtimeLocalized', element('view', VIEW, BACKGROUND + '<userDefinedRuntimeAttributes><userDefinedRuntimeAttribute type="localizedString" keyPath="a" value="Text"/></userDefinedRuntimeAttributes>', 'BOX-00-001'))
storyboard('CO-topClasses', scene(controller(attributes='customClass="Middle" customModule="Probe" customModuleProvider="target"'), objects=(
    '<customObject id="EXT-00-001" customClass="Zed"/>\n<customObject id="EXT-00-002" customClass="Alpha"/>\n<customObject id="EXT-00-003"/>\n<customObject id="EXT-00-004" customClass="Alpha" customModule="Probe"/>\n'
    '<tapGestureRecognizer id="GES-00-001" customClass="Beta"/>\n<view contentMode="scaleToFill" id="EXT-00-005" customClass="Quick">%s%s</view>\n' % (rect(), MASK))))
screen('CO-shortTexts', LABEL % ('Hi', 'LBL-00-001') + ''.join(element('textView', TEXTVIEW, '<string key="text">Hi</string>' + FONT14 + TRAITS, 'TXV-00-00%d' % i) for i in (1, 2)) + LABEL % ('Hi', 'LBL-00-002'))
WIDTH240 = rect(0, 0, 240, 128)
FONTS = ['<fontDescription key="fontDescription" type="%s" pointSize="%s"/>' % f for f in (('system', 12), ('system', 19), ('system', 21), ('system', 24), ('boldSystem', 14), ('boldSystem', 17), ('italicSystem', 17))]
FONTS += ['<fontDescription key="fontDescription" type="system" weight="%s" pointSize="17"/>' % w for w in ('thin', 'light', 'medium', 'heavy')]
FONTS += ['<fontDescription key="fontDescription" name="%s" family="%s" pointSize="17"/>' % f for f in (('HelveticaNeue', 'Helvetica Neue'), ('Georgia', 'Georgia'), ('Menlo-Regular', 'Menlo'), ('AvenirNext-Regular', 'Avenir Next'))]
FONTS += ['<fontDescription key="fontDescription" style="UICTFontTextStyle%s"/>' % s for s in ('Body', 'Caption1', 'Title1', 'Headline')]
for number, words in enumerate((WORDS, 'Où l’on n’a “rien” à faire… l’été, « tout » est à vous – même demain ! ' * 3)):
    many('WD-fonts%d' % number, 'textView', TEXTVIEW, [('', '<string key="text">%s</string>' % words[:280] + f + TRAITS) for f in FONTS], frame=WIDTH240)
# The same in a Base.lproj, where texts can be translated.
probe.OUTPUT = os.path.join(probe.OUTPUT, 'Base.lproj')
os.makedirs(probe.OUTPUT, exist_ok=True)
styled('base', ('Hi', NSFONT % 17))
styled('baseTwo', ('Hi ', NSFONT % 17 + NSCOLOR % 'Red'), ('you', NSFONT % 20))
styled('baseEmpty')
screen('SP-baseSpaces', element('label', PLAIN, '<string key="text"> </string>' + FONT17, 'LBL-00-001') + element('textView', TEXTVIEW, '<string key="text">%s</string>' % LONG[:310] + FONT14 + TRAITS, 'TXV-00-001')
       + element('label', PLAIN, '<string key="text">%s</string>' % LONG[:310] + FONT17, 'LBL-00-002'))
print(sum(len(files) for _, _, files in os.walk(os.path.join(HERE, 'last'))))
