#!/usr/bin/env python3
"""Writes the fourth round of probe documents to rest/: what the others left open. Orders that depend on
hashes, variations, styled texts, rare options, and texts of many lines (widths.m measures the characters)."""
import os

import generate_controls as probe
from generate_controls import *  # noqa: F403
from generate_screens import *  # noqa: F403

probe.OUTPUT = os.path.join(HERE, 'rest')
os.makedirs(probe.OUTPUT, exist_ok=True)

# Styled texts as Interface Builder writes them.
LABELLED = ('opaque="NO" userInteractionEnabled="NO" contentMode="left" lineBreakMode="tailTruncation" usesAttributedText="YES" baselineAdjustment="alignBaselines" adjustsFontSizeToFit="NO"')
FONT17 = '<fontDescription key="fontDescription" type="system" pointSize="17"/>'
for name, fragments in TEXTS.items():
    text = attributed('attributedText', *fragments)
    screen('RT-label-' + name, element('label', LABELLED, text + '<nil key="highlightedColor"/>', 'LBL-00-001'))
    screen('RT-view-' + name, element('textView', 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill" usesAttributedText="YES"', text + TRAITS, 'TXV-00-001'))
for side in ('left', 'center', 'right', 'justified', 'natural'):
    text = attributed('attributedText', ('Hi', NSFONT % 17 + PARAGRAPH.replace('center', side)))
    screen('RT-side-' + side, element('label', LABELLED, text + '<nil key="highlightedColor"/>', 'LBL-00-001')
           + element('textView', 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill" usesAttributedText="YES"', text + TRAITS, 'TXV-00-001')
           + element('textView', 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill" textAlignment="%s"' % side, '<string key="text">Hi</string>' + FONT14 + TRAITS, 'TXV-00-002')
           + element('textField', FIELD.replace('natural', side) + ' allowsEditingTextAttributes="YES"', FONT14 + TRAITS, 'TXF-00-001'))

# Orders.
NAMES = ('Cell', 'Row', 'Header', 'Switch', 'Detail', 'Photo', 'Footer', 'Banner', 'Zebra', 'apple', 'Item10')
for count in (3, 4, 5, 7, 11):
    screen('OR-table%d' % count, table(''.join(cell('reuseIdentifier="%s"' % n, id='CEL-00-%03d' % (i + 1), y=50 + 44 * i) for i, n in enumerate(NAMES[:count]))))
    screen('OR-collection%d' % count, collection(cells='<cells>%s</cells>' % ''.join(
        (COLLECTION_CELL % '').replace('"Cell"', '"%s"' % n).replace('CCL-00-001', 'CCL-00-%03d' % (i + 1)).replace('CCC-00-001', 'CCC-00-%03d' % (i + 1)) for i, n in enumerate(NAMES[:count]))))
SWITCH = CONTROL + ' on="YES"'
for name, ids in {
    'two': ('SWI-00-001', 'SWI-00-002'), 'twoSwapped': ('SWI-00-002', 'SWI-00-001'), 'three': ('Ab1-cD-eF2', 'zZ9-Qq-1aB', 'mN3-0p-XyZ'), 'five': ('SWI-00-00%d' % i for i in range(1, 6)),
    'eight': ('a%d-Bc-d%dE' % (i * 7, i) for i in range(8)), 'twelve': ('SWI-00-%03d' % (i * 3) for i in range(12)),
}.items():
    screen('OR-switches-' + name, ''.join(element('switch', SWITCH, '', id, rect(20, 20 + 40 * i)) for i, id in enumerate(ids)))
screen('OR-runtime', ''.join(element('view', VIEW, BACKGROUND + RUNTIME, 'BOX-00-00%d' % i, rect(20, 20 + 40 * i)) for i in range(1, 7)))
HELPERS = ('<tapGestureRecognizer id="GES-00-001"/>\n<customObject id="EXT-00-001" customClass="Helper"/>\n<view contentMode="scaleToFill" id="EXT-00-002">%s%s%s</view>\n'
           '<customObject id="EXT-00-003"/>\n<swipeGestureRecognizer id="GES-00-002"/>\n<customObject id="EXT-00-000" customClass="Zed"/>\n' % (rect(), MASK, BACKGROUND))
storyboard('OR-top-table', scene(controller(tag='tableViewController', view=table(key='key="view" ', fixed=False)), objects=HELPERS))
storyboard('OR-top-navigation', scene(container('navigationController', NAVBAR % ('', '') + ROOTED).split('<objects>\n')[1].split('<placeholder')[0], objects=HELPERS), SECOND)
storyboard('OR-top-plain', scene(controller(), objects=HELPERS))
screen('OR-events', element('switch', SWITCH, connections(*('<action selector="%s:" destination="VC0-00-001" eventType="%s" id="ACT-00-%03d"/>' % (s, e, i) for i, (s, e) in enumerate((
    ('b', 'valueChanged'), ('a', 'valueChanged'), ('z', 'touchDown'), ('c', 'menuActionTriggered'), ('y', 'primaryActionTriggered'))))), 'SWI-00-001')
       + element('switch', SWITCH, connections('<action selector="a:" destination="VC0-00-001" eventType="valueChanged" id="ACT-00-011"/>'), 'SWI-00-000'))

# Variations by size class.
def varied(name, tag, attributes, inner, *variations, more=''):
    screen('VA-' + name, element(tag, attributes, inner + ''.join('<variation key="%s" %s>%s</variation>' % v for v in variations), 'BOX-00-001') + more)


RED = '<color key="%s" systemColor="systemRedColor"/>'
varied('shownHidden', 'view', VIEW, BACKGROUND, ('widthClass=compact', 'hidden="YES"', ''))
varied('shownColor', 'view', VIEW, BACKGROUND, ('heightClass=regular-widthClass=compact', '', RED % 'backgroundColor'))
varied('shownFont', 'label', LABELLED.replace(' usesAttributedText="YES"', '') + ' text="In"', FONT17, ('widthClass=compact', '', FONT14))
varied('shownStack', 'stackView', 'opaque="NO" contentMode="scaleToFill" axis="vertical" spacing="3"', '<subviews>%s</subviews>' % element('view', VIEW, BACKGROUND, 'BOX-00-002'),
       ('widthClass=compact', 'axis="horizontal" spacing="5" alignment="center" distribution="fillEqually"', ''))
varied('several', 'view', VIEW, BACKGROUND, ('heightClass=compact', 'hidden="YES"', RED % 'backgroundColor'), ('heightClass=compact-widthClass=compact', 'hidden="NO"', ''),
       ('widthClass=regular', '', RED % 'backgroundColor'), ('heightClass=regular-widthClass=regular', 'hidden="YES"', ''))
varied('tint', 'view', VIEW, BACKGROUND, ('heightClass=compact', '', RED % 'tintColor'))
varied('label', 'label', LABELLED.replace(' usesAttributedText="YES"', '') + ' text="In"', FONT17 + RED % 'textColor',
       ('heightClass=compact', 'textAlignment="center" adjustsFontSizeToFit="YES" lineBreakMode="clip"', RED.replace('Red', 'Green') % 'textColor' + RED % 'highlightedColor' + RED % 'shadowColor'))
varied('image', 'imageView', 'contentMode="scaleToFill" image="LaunchLogo"', '', ('heightClass=compact', 'image="star" catalog="system" highlighted="YES"', ''))
varied('button', 'button', CONFIGURED, FONT17 + STATE, ('heightClass=compact', '', FONT14))
varied('field', 'textField', FIELD + ' text="A"', FONT17 + TRAITS, ('heightClass=compact', '', FONT14 + RED % 'textColor'))
varied('textView', 'textView', 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill" text="A"', FONT17 + TRAITS, ('heightClass=compact', '', FONT14 + RED % 'textColor'))
varied('stack', 'stackView', 'opaque="NO" contentMode="scaleToFill" axis="vertical" spacing="3"', '<subviews>%s</subviews>' % element('view', VIEW, BACKGROUND, 'BOX-00-002'),
       ('heightClass=compact', 'spacing="5" alignment="center" distribution="fillEqually" baselineRelativeArrangement="YES"', ''))
varied('order', 'view', VIEW, BACKGROUND, ('heightClass=compact', 'hidden="YES"', ''), more=''.join(
    element('view', VIEW, BACKGROUND + '<variation key="heightClass=compact" hidden="YES"/>', 'BOX-00-00%d' % i, rect(20, 100 + 50 * i)) for i in (5, 3, 4, 2, 6)))
varied('margins', 'view', VIEW, BACKGROUND + '<edgeInsets key="layoutMargins" top="9" left="8" bottom="7" right="6"/>',
       ('heightClass=compact', '', '<edgeInsets key="layoutMargins" top="1" left="2" bottom="3" right="4"/>'))
varied('dark', 'view', VIEW, BACKGROUND, ('userInterfaceStyle=dark', 'hidden="YES"', ''))
CONSTRAINTS = ('<constraints><constraint firstAttribute="height" constant="40" id="CON-00-001">%s</constraint><constraint firstAttribute="width" constant="40" id="CON-00-002">%s</constraint></constraints>')
varied('priority', 'view', VIEW, BACKGROUND + CONSTRAINTS % ('<variation key="heightClass=compact" priority="700"/>', '<variation key="heightClass=compact" constant="20" priority="700"/>'))
varied('constants', 'view', VIEW, BACKGROUND + CONSTRAINTS % ('<variation key="heightClass=compact" constant="20"/><variation key="widthClass=regular" constant="25"/>', '<variation key="widthClass=compact" constant="30"/>'))
varied('installed', 'view', VIEW, BACKGROUND + (CONSTRAINTS % ('<variation key="heightClass=compact" installed="YES"/>', '')).replace('constant="40" id="CON-00-001"', 'constant="40" installed="NO" id="CON-00-001"'))
MASKED = '<subviews>%s</subviews>' % ''.join(element('view', VIEW, BACKGROUND, 'BOX-00-00%d' % i) for i in (4, 2, 3))
varied('masks', 'view', VIEW, MASKED + BACKGROUND + CONSTRAINTS % ('', '') + '<variation key="default"><mask key="subviews"><exclude reference="BOX-00-002"/><exclude reference="BOX-00-004"/></mask>'
       '<mask key="constraints"><exclude reference="CON-00-002"/></mask></variation>',
       ('heightClass=compact', '', '<mask key="subviews"><include reference="BOX-00-002"/><include reference="BOX-00-004"/><exclude reference="BOX-00-003"/></mask><mask key="constraints"><include reference="CON-00-002"/></mask>'),
       ('widthClass=compact', '', '<mask key="subviews"><include reference="BOX-00-002"/></mask>'))

# Options left out before.
screen('MO-page', element('pageControl', ALLVIEW + ALLCONTROL + 'hidesForSinglePage="YES" currentPage="1" numberOfPages="4" preferredIndicatorImage="LaunchLogo" allowsContinuousInteraction="NO" backgroundStyle="minimal"',
                          VIEWCOLORS + COLOR % 'pageIndicatorTintColor' + COLOR % 'currentPageIndicatorTintColor'))
screen('MO-progress', element('progressView', ALLVIEW + 'progress="0.25" progressViewStyle="bar" progressImage="LaunchLogo" trackImage="LaunchLogo"', VIEWCOLORS + COLOR % 'progressTintColor' + COLOR % 'trackTintColor'))
screen('MO-activity', element('activityIndicatorView', ALLVIEW + 'hidesWhenStopped="YES" animating="YES" style="large"', VIEWCOLORS + COLOR % 'color'))
for mode in ('dateAndTime', 'date', 'time', 'countDownTimer'):
    many('MO-picker-' + mode, 'datePicker', 'contentMode="scaleToFill" contentHorizontalAlignment="center" contentVerticalAlignment="center"',
         ['datePickerMode="%s" minuteInterval="1" style="%s"' % (mode, s) for s in ('automatic', 'wheels', 'compact', 'inline')])
SEARCH = 'contentMode="redraw" '
many('MO-search', 'searchBar', SEARCH, [(a, TRAITS + i) for a, i in (
    ('prompt="B"', ''), ('showsScopeBar="YES"', ''), ('showsScopeBar="YES" prompt="B"', ''), ('showsScopeBar="YES"', '<scopeButtonTitles><string>A</string></scopeButtonTitles>'), ('translucent="NO"', ''),
    ('searchBarStyle="minimal" translucent="NO"', ''), ('searchBarStyle="minimal" opaque="NO"', ''))])
FONTED = '<textAttributes key="%s"><fontDescription key="fontDescription" type="system" pointSize="20"/><color key="textColor" systemColor="systemRedColor"/></textAttributes>'
for name, inner in {
    'shadow': RED % 'shadowColor', 'large': FONTED % 'largeTitleTextAttributes', 'title': (FONTED % 'titleTextAttributes').replace('<color key="textColor" systemColor="systemRedColor"/>', ''),
    'titleColor': '<textAttributes key="titleTextAttributes"><color key="textColor" systemColor="systemRedColor"/></textAttributes>',
    'images': '<imageReference key="backgroundImage" image="LaunchLogo"/><imageReference key="shadowImage" image="LaunchLogo"/>',
}.items():
    screen('MO-appearance-' + name, element('navigationBar', 'contentMode="scaleToFill"', ''.join('<navigationBarAppearance key="%s">%s</navigationBarAppearance>' % (k, inner) for k in (
        'standardAppearance', 'scrollEdgeAppearance')) + '<items><navigationItem title="T" id="NAV-00-001"/></items>'))
ITEMSTATE = '<%s key="%s"><color key="iconColor" systemColor="systemRedColor"/><textAttributes key="titleTextAttributes"><color key="textColor" systemColor="systemRedColor"/></textAttributes></%s>'
for name, inner in {'shadow': RED % 'shadowColor', 'plain': '', 'centered': RED % 'backgroundColor'}.items():
    screen('MO-tabs-' + name, element('tabBar', 'contentMode="scaleToFill"', '<tabBarAppearance key="standardAppearance" %s>%s</tabBarAppearance><tabBarAppearance key="scrollEdgeAppearance">%s</tabBarAppearance>' % (
        'stackedItemPositioning="centered" stackedItemWidth="30" stackedItemSpacing="4"' if name == 'centered' else '', inner, inner) + '<items><tabBarItem title="A" id="ITM-00-001"/></items>'))
for corners in ('small', 'medium', 'large', 'capsule', 'fixed'):
    many('MO-corners-' + corners, 'button', CONFIGURED, [('', STATE + configuration('filled', 'title="A" buttonSize="%s" cornerStyle="%s"' % (s, corners))) for s in ('mini', 'small', 'medium', 'large')])
GUIDED = element('view', VIEW, BACKGROUND + '<constraints>%s</constraints><viewLayoutGuide key="safeArea" id="SAG-00-009"/><viewLayoutGuide key="keyboard" %%s id="KBG-00-001"/>' % (
    pin('KBG-00-001', 'top', 'SAG-00-009', 'bottom')), 'BOX-00-001')
screen('MO-keyboard', GUIDED % 'followsUndockedKeyboard="YES" usesBottomSafeArea="NO"')
for name, (tag, attributes) in {
    'fingers': ('tapGestureRecognizer', 'numberOfTouchesRequired="2"'), 'long': ('pongPressGestureRecognizer', 'allowableMovement="20" minimumPressDuration="1" numberOfTapsRequired="1" numberOfTouchesRequired="2"'),
    'swipe': ('swipeGestureRecognizer', 'numberOfTouchesRequired="2" direction="up"'), 'edge': ('screenEdgePanGestureRecognizer', ''), 'pan': ('panGestureRecognizer', 'allowedScrollTypesMask="1"'),
}.items():
    screen('MO-gesture-' + name, '', objects='<%s %s id="GES-00-001">%s</%s>\n' % (tag, attributes, '<rectEdge key="edges" left="YES" bottom="YES"/>' if name == 'edge' else '', tag))
storyboard('MO-popover', scene(controller(view=root(button(inner=connections(segue('popoverPresentation', 'popoverAnchorView="CTL-00-001"',
    '<popoverArrowDirection key="popoverArrowDirection" up="YES"/><passthroughViews><outlet destination="LBL-00-001" id="OUT-00-009"/></passthroughViews>'))).replace('BTN-00-001', 'CTL-00-001')
    + LABEL % ('In', 'LBL-00-001')))), SECOND)
WINDOW = '<window opaque="NO" clearsContextBeforeDrawing="NO" contentMode="scaleToFill" %s id="WIN-00-001">%s%s%s</window>'
xib('MO-window', WINDOW % ('', rect('0.0', '0.0', 320, 480), MASK, BACKGROUND))
xib('MO-windowRoot', WINDOW % ('visibleAtLaunch="YES" resizesToFullScreen="NO"', rect('0.0', '0.0', 393, 852), MASK, BACKGROUND + connections('<outlet property="rootViewController" destination="VC0-00-001" id="OUT-00-001"/>'))
    + '<viewController id="VC0-00-001"/>')
xib('MO-placeholder', top_view(LABEL % ('In', 'LBL-00-001')) + '<placeholder placeholderIdentifier="Thing" id="PLC-00-001" customClass="Helper">%s</placeholder>' % connections(
    '<outlet property="label" destination="LBL-00-001" id="OUT-00-001"/>'))
xib('MO-tabs', '<tabBarController id="VC0-00-001">%s<viewControllers><viewController id="VC0-00-002">%s</viewController><viewController id="VC0-00-003"/></viewControllers></tabBarController>' % (TABBAR % '', root(number=2)))
storyboard('MO-avkit', scene(controller(tag='avPlayerViewController', view=None, attributes='showsPlaybackControls="NO" allowsPictureInPicturePlayback="NO" videoGravity="AVLayerVideoGravityResizeAspectFill"')))
storyboard('MO-glkit', scene(controller(tag='glkViewController', attributes='preferredFramesPerSecond="60" pauseOnWillResignActive="NO" resumeOnDidBecomeActive="NO"', view=root().replace(
    '<view ', '<glkView drawableColorFormat="RGB565" drawableDepthFormat="24" drawableStencilFormat="8" drawableMultisample="4X" enableSetNeedsDisplay="NO" ', 1).replace('</view>', '</glkView>'))))
storyboard('MO-hosting', scene(controller(tag='hostingController', view='', attributes='customClass="Host" customModule="Probe" customModuleProvider="target"')))
storyboard('MO-split', scene(controller(connections(*(segue('relationship', 'relationship="%s"' % r, destination='VC0-00-%03d' % n, id='SEG-00-%03d' % n) for n, r in ((2, 'masterViewController'), (3, 'detailViewController'), (4, 'compactViewController')))),
    tag='splitViewController', view='', attributes='style="doubleColumn" preferredDisplayMode="oneBesideSecondary" preferredPrimaryColumnWidth="250" minimumPrimaryColumnWidth="200" displayModeButtonVisibility="never"')),
    *(scene(controller(number=n), n) for n in (2, 3, 4)))
screen('MO-web', element('wkWebView', 'contentMode="scaleToFill" allowsLinkPreview="NO"', BACKGROUND + '<wkWebViewConfiguration key="configuration" allowsInlineMediaPlayback="YES" suppressesIncrementalRendering="YES">'
       '<dataDetectorTypes key="dataDetectorTypes" phoneNumber="YES" address="YES" calendarEvent="YES"/><audiovisualMediaTypes key="mediaTypesRequiringUserActionForPlayback" audio="YES"/><wkPreferences key="preferences"/></wkWebViewConfiguration>', 'WEB-00-001'))

# The height of a text view's content depends on where its text wraps.
WORDS = ('Lorem ipsum dolor sit er elit lamet, consectetaur cillium adipisicing pecu, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation '
         'ullamco laboris nisi ut aliquip ex ea commodo consequat.')
many('WD-words', 'textView', 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill"', [('', '<string key="text">%s</string>' % t + f + TRAITS) for t in (
    WORDS, 'a ' * 400, 'one\n\ntwo\n', 'well-known and/or so-called words ' * 8, 'https://example.com/a/very/long/path/that/goes/on/and/on/for/ever ' * 3, '\n', ' ' * 300) for f in (FONT14, FONT17)], frame=rect(0, 0, 240, 128))
print(len(os.listdir(probe.OUTPUT)))
