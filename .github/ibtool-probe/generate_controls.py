#!/usr/bin/env python3
"""Writes the probe documents for controls, containers, scenes, segues and XIBs to controls/."""
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
OUTPUT = os.path.join(HERE, 'controls')
HEADER = '''<?xml version="1.0" encoding="UTF-8" standalone="no"?>
<document type="com.apple.InterfaceBuilder3.CocoaTouch.%s" version="3.0" toolsVersion="23504" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES" useTraitCollections="YES" useSafeAreas="YES" colorMatched="YES"%s>
    <device id="retina6_12" orientation="portrait" appearance="light"/>
    <dependencies>
        <plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="23506"/>
        <capability name="Image references" minToolsVersion="12.0"/>
        <capability name="Named colors" minToolsVersion="9.0"/>
        <capability name="Safe area layout guides" minToolsVersion="9.0"/>
        <capability name="System colors in document resources" minToolsVersion="11.0"/>
        <capability name="documents saved in the Xcode 8 format" minToolsVersion="8.0"/>
    </dependencies>
'''
FIXED = 'translatesAutoresizingMaskIntoConstraints="NO"'
CONTROL = 'opaque="NO" contentMode="scaleToFill" contentHorizontalAlignment="center" contentVerticalAlignment="center"'
MASK = '<autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>'
BACKGROUND = '<color key="backgroundColor" systemColor="systemBackgroundColor"/>'
BLUE = 'red="0.1" green="0.2" blue="0.3" alpha="1" colorSpace="custom" customColorSpace="sRGB"'
names = set()


def save(name, text):
    assert name.lower() not in names, name
    names.add(name.lower())
    with open(os.path.join(OUTPUT, name), 'w') as file:
        file.write(text)


def resources(text):
    lines = []
    for image, system in sorted(set(re.findall(r'[iI]mage="([^"]+)"( catalog="system")?', text))):
        size = ('128', '122') if system else ('200', '200')
        lines.append('<image name="%s"%s width="%s" height="%s"/>' % (image, system, *size))
    for color in sorted(set(re.findall(r'systemColor="([^"]+)"', text))):
        lines.append('<systemColor name="%s"><color white="1" alpha="1" colorSpace="custom" '
                     'customColorSpace="genericGamma22GrayColorSpace"/></systemColor>' % color)
    return '<resources>\n%s\n</resources>\n' % '\n'.join(lines)


def rect(x=20, y=100, width=200, height=40, key='frame'):
    return '<rect key="%s" x="%s" y="%s" width="%s" height="%s"/>' % (key, x, y, width, height)


def element(tag, attributes='', inner='', id='CTL-00-001', frame=None, fixed=True):
    return '<%s %s %s id="%s">\n%s\n%s\n</%s>\n' % (
        tag, attributes, FIXED if fixed else '', id, rect() if frame is None else frame, inner, tag)


def root(views='', number=1, extra=''):
    return '''<view key="view" contentMode="scaleToFill" id="VW0-00-%03d">
%s
%s
<subviews>
%s
</subviews>
<viewLayoutGuide key="safeArea" id="SAG-00-%03d"/>
%s
%s</view>
''' % (number, rect('0.0', '0.0', 393, 852), MASK, views, number, BACKGROUND, extra)


def scene(controller, number=1, objects=''):
    return '''<scene sceneID="SCN-00-%03d">
<objects>
%s<placeholder placeholderIdentifier="IBFirstResponder" id="FR0-00-%03d" userLabel="First Responder" sceneMemberID="firstResponder"/>
%s</objects>
<point key="canvasLocation" x="%d" y="0.0"/>
</scene>
''' % (number, controller, number, objects, number * 900)


def controller(inner='', number=1, attributes='', tag='viewController', view=None):
    view = root(number=number) if view is None else view
    return '<%s %s id="VC0-00-%03d" sceneMemberID="viewController">\n%s%s</%s>\n' % (tag, attributes, number, view, inner, tag)


def storyboard(name, *scenes, initial='VC0-00-001'):
    text = '<scenes>\n%s</scenes>\n' % ''.join(scenes)
    text = HEADER % ('Storyboard.XIB', ' initialViewController="%s"' % initial if initial else '') + text + resources(text)
    save(name + '.storyboard', text + '</document>\n')


def screen(name, views, extra='', inner='', objects='', attributes=''):
    """One view controller whose view holds `views`."""
    storyboard(name, scene(controller(inner, view=root(views, extra=extra), attributes=attributes), objects=objects))


def xib(name, objects, owner='', owner_class=''):
    text = '''<objects>
<placeholder placeholderIdentifier="IBFilesOwner" id="-1" userLabel="File's Owner"%s>%s</placeholder>
<placeholder placeholderIdentifier="IBFirstResponder" id="-2" customClass="UIResponder"/>
%s</objects>
''' % (owner_class, owner, objects)
    save(name + '.xib', HEADER % ('XIB', '') + text + resources(text) + '</document>\n')


def variants(prefix, make, options):
    """One document for each option: `name: arguments of make`."""
    for name, (args, kwargs) in options.items():
        screen('%s-%s' % (prefix, name), make(*args, **kwargs))


def o(*args, **kwargs):
    return args, kwargs


# MARK: Buttons
def button(state='<state key="normal" title="Button"/>', attributes='buttonType="system" lineBreakMode="middleTruncation"',
           inner='', id='BTN-00-001'):
    return element('button', CONTROL + ' ' + attributes, state + '\n' + inner, id)


def configuration(style='plain', attributes='title="Button"', inner=''):
    return '<buttonConfiguration key="configuration" style="%s" %s>%s</buttonConfiguration>' % (style, attributes, inner)


SYSTEM = 'buttonType="system" lineBreakMode="middleTruncation"'
variants('BT', button, {
    'plainOld': o(),
    'custom': o(attributes='lineBreakMode="middleTruncation"'),
    'rounded': o(attributes='buttonType="roundedRect" lineBreakMode="middleTruncation"'),
    'infoLight': o('', 'buttonType="infoLight" lineBreakMode="middleTruncation"'),
    'infoDark': o('', 'buttonType="infoDark" lineBreakMode="middleTruncation"'),
    'detail': o('', 'buttonType="detailDisclosure" lineBreakMode="middleTruncation"'),
    'contactAdd': o('', 'buttonType="contactAdd" lineBreakMode="middleTruncation"'),
    'close': o('', 'buttonType="close" lineBreakMode="middleTruncation"'),
    'titleColor': o('<state key="normal" title="Go"><color key="titleColor" systemColor="systemRedColor"/></state>'),
    'titleShadow': o('<state key="normal" title="Go"><color key="titleShadowColor" %s/></state>' % BLUE),
    'image': o('<state key="normal" title="Go" image="star.fill" catalog="system"/>'),
    'imageAsset': o('<state key="normal" image="LaunchLogo"/>'),
    'backgroundImage': o('<state key="normal" title="Go" backgroundImage="LaunchLogo"/>'),
    'symbolConfiguration': o('<state key="normal" image="star" catalog="system"><preferredSymbolConfiguration '
                             'key="preferredSymbolConfiguration" configurationType="pointSize" pointSize="24" weight="bold"/></state>'),
    'states': o('<state key="normal" title="A"/>\n<state key="disabled" title="B"/>\n<state key="selected" title="C"/>\n'
                '<state key="highlighted" title="D"/>'),
    'selected': o(attributes=SYSTEM + ' selected="YES"'),
    'disabled': o(attributes=SYSTEM + ' enabled="NO"'),
    'highlighted': o(attributes=SYSTEM + ' highlighted="YES"'),
    'font': o(inner='<fontDescription key="fontDescription" type="boldSystem" pointSize="20"/>'),
    'fontStyle': o(inner='<fontDescription key="fontDescription" style="UICTFontTextStyleHeadline"/>'),
    'lineBreak': o(attributes='buttonType="system" lineBreakMode="wordWrap"'),
    'adjustsImage': o(attributes=SYSTEM + ' adjustsImageWhenHighlighted="NO" adjustsImageWhenDisabled="NO"'),
    'shadow': o(attributes=SYSTEM + ' showsTouchWhenHighlighted="YES" reversesTitleShadowWhenHighlighted="YES"'),
    'insets': o(inner='<inset key="contentEdgeInsets" minX="1" minY="2" maxX="3" maxY="4"/>'
                      '<inset key="titleEdgeInsets" minX="5" minY="6" maxX="7" maxY="8"/>'
                      '<inset key="imageEdgeInsets" minX="9" minY="10" maxX="11" maxY="12"/>'),
    'pointer': o(attributes=SYSTEM + ' pointerInteraction="YES"'),
    'menuPrimary': o(attributes=SYSTEM + ' showsMenuAsPrimaryAction="YES" changesSelectionAsPrimaryAction="YES"'),
    'tint': o(inner='<color key="tintColor" systemColor="systemRedColor"/>'),
    'empty': o('<state key="normal"/>'),
})
variants('BC', button, {
    'plain': o(inner=configuration()),
    'gray': o(inner=configuration('gray')),
    'tinted': o(inner=configuration('tinted')),
    'filled': o(inner=configuration('filled')),
    'borderless': o(inner=configuration('borderless')),
    'bordered': o(inner=configuration('bordered')),
    'borderedTinted': o(inner=configuration('borderedTinted')),
    'borderedProminent': o(inner=configuration('borderedProminent')),
    'glass': o(inner=configuration('glass')),
    'prominentGlass': o(inner=configuration('prominentGlass')),
    'subtitle': o(inner=configuration('filled', 'title="Button" subtitle="More"')),
    'image': o(inner=configuration('filled', 'image="star.fill" catalog="system" title="Button"')),
    'imageTrailing': o(inner=configuration('filled', 'image="star.fill" catalog="system" title="Button" imagePlacement="trailing" imagePadding="8"')),
    'cornerCapsule': o(inner=configuration('filled', 'title="Button" cornerStyle="capsule"')),
    'cornerLarge': o(inner=configuration('filled', 'title="Button" cornerStyle="large"')),
    'sizeLarge': o(inner=configuration('filled', 'title="Button" buttonSize="large"')),
    'sizeSmall': o(inner=configuration('filled', 'title="Button" buttonSize="small"')),
    'activity': o(inner=configuration('filled', 'title="Button" showsActivityIndicator="YES"')),
    'titleAlignment': o(inner=configuration('filled', 'title="Button" subtitle="More" titleAlignment="center" titlePadding="3"')),
    'foreground': o(inner=configuration('filled', inner='<color key="baseForegroundColor" systemColor="systemRedColor"/>')),
    'background': o(inner=configuration('filled', inner='<color key="baseBackgroundColor" %s/>' % BLUE)),
    'insets': o(inner=configuration('filled', inner='<directionalEdgeInsets key="contentInsets" top="1" leading="2" bottom="3" trailing="4"/>')),
    'font': o(inner=configuration('filled', inner='<fontDescription key="titleFontDescription" type="boldSystem" pointSize="20"/>')),
    'fontStyle': o(inner=configuration('filled', inner='<fontDescription key="titleFontDescription" style="UICTFontTextStyleHeadline"/>')),
    'symbol': o(inner=configuration('filled', 'image="star.fill" catalog="system"', '<preferredSymbolConfiguration '
                                    'key="preferredSymbolConfigurationForImage" configurationType="pointSize" pointSize="24"/>')),
    'backgroundConfiguration': o(inner=configuration('filled', inner='<backgroundConfiguration key="background" cornerRadius="9" strokeWidth="2">'
                                                     '<color key="strokeColor" systemColor="systemRedColor"/></backgroundConfiguration>')),
    'attributed': o(inner=configuration('filled', '', '<attributedString key="attributedTitle"><fragment content="Bold"><attributes>'
                                        '<font key="NSFont" metaFont="system" size="20"/></attributes></fragment></attributedString>')),
})
screen('BC-two', button(inner=configuration()) + button(inner=configuration('filled', 'title="Other"'), id='BTN-00-002'))


# MARK: Text
def field(attributes='', inner='<textInputTraits key="textInputTraits"/>', font='<fontDescription key="fontDescription" type="system" pointSize="14"/>',
          border='borderStyle="roundedRect"', id='TXF-00-001'):
    return element('textField', 'opaque="NO" contentMode="scaleToFill" contentHorizontalAlignment="left" contentVerticalAlignment="center" '
                   'textAlignment="natural" minimumFontSize="17" %s %s' % (border, attributes), font + '\n' + inner, id)


def traits(attributes):
    return '<textInputTraits key="textInputTraits" %s/>' % attributes


variants('TF', field, {
    'plain': o(),
    'text': o('text="Hello"'),
    'placeholder': o('placeholder="Name"'),
    'borderNone': o(border=''),
    'borderLine': o(border='borderStyle="line"'),
    'borderBezel': o(border='borderStyle="bezel"'),
    'clearWhileEditing': o('clearButtonMode="whileEditing"'),
    'clearAlways': o('clearButtonMode="always" clearsOnBeginEditing="YES"'),
    'fitWidth': o('adjustsFontSizeToFit="NO"'),
    'disabled': o('enabled="NO"'),
    'color': o(inner='<color key="textColor" systemColor="systemRedColor"/><textInputTraits key="textInputTraits"/>'),
    'backgroundImage': o('background="LaunchLogo" disabledBackground="LaunchLogo"', border=''),
    'secure': o(inner=traits('secureTextEntry="YES"')),
    'keyboard': o(inner=traits('keyboardType="emailAddress"')),
    'returnKey': o(inner=traits('returnKeyType="done" enablesReturnKeyAutomatically="YES"')),
    'capitalization': o(inner=traits('autocapitalizationType="words" autocorrectionType="no" spellCheckingType="no"')),
    'appearance': o(inner=traits('keyboardAppearance="alert"')),
    'smart': o(inner=traits('smartDashesType="no" smartInsertDeleteType="no" smartQuotesType="no"')),
    'contentType': o(inner=traits('textContentType="email"')),
    'fontStyle': o(font='<fontDescription key="fontDescription" style="UICTFontTextStyleBody"/>'),
    'attributed': o('', '<attributedString key="attributedText"><fragment content="Hi"/></attributedString><textInputTraits key="textInputTraits"/>'),
})


def text_view(attributes='', inner='', text='<string key="text">Lorem ipsum</string>', color='<color key="textColor" systemColor="labelColor"/>',
              input='<textInputTraits key="textInputTraits" autocapitalizationType="sentences"/>', background=BACKGROUND):
    return element('textView', 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill" textAlignment="natural" ' + attributes,
                   '\n'.join([background, text, color, '<fontDescription key="fontDescription" type="system" pointSize="14"/>', input, inner]), 'TXV-00-001')


variants('TV', text_view, {
    'plain': o(),
    'notEditable': o('editable="NO"'),
    'notSelectable': o('editable="NO" selectable="NO"'),
    'detectors': o('editable="NO"', '<dataDetectorType key="dataDetectorTypes" phoneNumber="YES" link="YES"/>'),
    'notScrollable': o('scrollEnabled="NO"'),
    'keyboardDismiss': o('keyboardDismissMode="interactive"'),
    'allowsEditing': o('allowsEditingTextAttributes="YES"'),
    'noColor': o(color='', background=''),
    'empty': o(text=''),
    'attributed': o(text='<attributedString key="attributedText"><fragment content="Hello"><attributes><color key="NSColor" %s/>'
                         '<font key="NSFont" metaFont="system" size="14"/></attributes></fragment></attributedString>' % BLUE, color=''),
})

# MARK: Other controls
HUG = 'horizontalHuggingPriority="750" verticalHuggingPriority="750"'
COLOR = '<color key="%s" systemColor="systemRedColor"/>'
SIMPLE = {
    'switch': (CONTROL + ' ' + HUG, {
        'on': ('on="YES"', ''), 'off': ('', ''), 'onTint': ('on="YES"', COLOR % 'onTintColor'), 'thumb': ('on="YES"', COLOR % 'thumbTintColor'),
        'style': ('on="YES" style="checkbox"', ''), 'title': ('on="YES" title="Hi"', '')}),
    'slider': (CONTROL, {
        'plain': ('value="0.5" minValue="0.0" maxValue="1"', ''), 'range': ('value="5" minValue="1" maxValue="10" continuous="NO"', ''),
        'tints': ('value="0.5" minValue="0.0" maxValue="1"', COLOR % 'minimumTrackTintColor' + COLOR % 'maximumTrackTintColor' + COLOR % 'thumbTintColor'),
        'images': ('value="0.5" minValue="0.0" maxValue="1" minimumValueImage="LaunchLogo" maximumValueImage="LaunchLogo"', '')}),
    'segmentedControl': ('opaque="NO" contentMode="scaleToFill" contentHorizontalAlignment="left" contentVerticalAlignment="top" segmentControlStyle="plain"', {
        'plain': ('selectedSegmentIndex="0"', '<segments><segment title="First"/><segment title="Second"/></segments>'),
        'noSelection': ('', '<segments><segment title="First"/><segment title="Second"/></segments>'),
        'images': ('selectedSegmentIndex="1"', '<segments><segment title="" image="star" catalog="system"/><segment title="Second"/></segments>'),
        'options': ('selectedSegmentIndex="0" momentary="YES"', '<segments><segment title="First" enabled="NO"/><segment title="Second" width="50"/>'
                    '<segment title="Third"><size key="contentOffset" width="3" height="4"/></segment></segments>'),
        'tint': ('selectedSegmentIndex="0" apportionsSegmentWidthsByContent="YES"', '<segments><segment title="A"/><segment title="B"/></segments>'
                 + COLOR % 'selectedSegmentTintColor')}),
    'stepper': (CONTROL, {
        'plain': ('maximumValue="100"', ''), 'options': ('value="3" minimumValue="-5" maximumValue="50" stepValue="2" wraps="YES"', ''),
        'manual': ('maximumValue="100" autorepeat="NO" continuous="NO"', '')}),
    'progressView': ('opaque="NO" contentMode="scaleToFill" verticalHuggingPriority="750"', {
        'plain': ('progress="0.5"', ''), 'bar': ('progressViewStyle="bar" progress="0.25"', ''),
        'tints': ('progress="0.5"', COLOR % 'progressTintColor' + COLOR % 'trackTintColor')}),
    'activityIndicatorView': ('opaque="NO" contentMode="scaleToFill" ' + HUG, {
        'medium': ('style="medium"', ''), 'large': ('animating="YES" style="large"', ''),
        'color': ('hidesWhenStopped="YES" style="medium"', COLOR % 'color'), 'gray': ('style="gray"', '')}),
    'pageControl': (CONTROL, {
        'plain': ('numberOfPages="3"', ''), 'options': ('hidesForSinglePage="YES" defersCurrentPageDisplay="YES" currentPage="1" numberOfPages="4"', ''),
        'tints': ('numberOfPages="3"', COLOR % 'pageIndicatorTintColor' + COLOR % 'currentPageIndicatorTintColor'),
        'style': ('numberOfPages="3" backgroundStyle="prominent"', '')}),
    'datePicker': ('contentMode="scaleToFill" contentHorizontalAlignment="center" contentVerticalAlignment="center"', {
        'compact': ('datePickerMode="dateAndTime" minuteInterval="1" style="compact"', ''),
        'wheels': ('datePickerMode="date" minuteInterval="1" style="wheels"', ''),
        'inline': ('datePickerMode="time" minuteInterval="5" style="inline"', ''),
        'countDown': ('datePickerMode="countDownTimer" minuteInterval="1" style="wheels" useCurrentDate="NO" countDownDuration="60"', ''),
        'dates': ('datePickerMode="date" minuteInterval="1" style="compact" useCurrentDate="NO"', '<date key="date" timeIntervalSinceReferenceDate="700000000"/>'
                  '<date key="minimumDate" timeIntervalSinceReferenceDate="600000000"/><date key="maximumDate" timeIntervalSinceReferenceDate="800000000"/>'),
        'locale': ('datePickerMode="date" minuteInterval="1" style="compact"', '<locale key="locale" localeIdentifier="fr_FR"/>')}),
    'pickerView': ('contentMode="scaleToFill"', {'plain': ('', '')}),
    'colorWell': (CONTROL, {'plain': ('', ''), 'color': ('title="Pick" supportsAlpha="NO"', COLOR % 'selectedColor')}),
    'searchBar': ('contentMode="redraw"', {
        'plain': ('', '<textInputTraits key="textInputTraits"/>'), 'text': ('text="A" prompt="B" placeholder="C"', '<textInputTraits key="textInputTraits"/>'),
        'buttons': ('showsCancelButton="YES" showsBookmarkButton="YES" showsSearchResultsButton="YES"', '<textInputTraits key="textInputTraits"/>'),
        'minimal': ('searchBarStyle="minimal" barStyle="black" translucent="NO"', '<textInputTraits key="textInputTraits" returnKeyType="search"/>'),
        'scopes': ('showsScopeBar="YES"', COLOR % 'barTintColor' + '<textInputTraits key="textInputTraits"/><scopeButtonTitles><string>A</string>'
                   '<string>B</string></scopeButtonTitles>')}),
    'wkWebView': ('contentMode="scaleToFill"', {'plain': ('', '<wkWebViewConfiguration key="configuration"><audiovisualMediaTypes key="mediaTypesRequiringUserActionForPlayback" '
                                                          'none="YES"/><wkPreferences key="preferences"/></wkWebViewConfiguration>')}),
    'mapView': ('clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill" mapType="standard"', {'plain': ('', ''), 'user': ('showsUserLocation="YES" zoomEnabled="NO"', '')}),
}
for tag, (attributes, options) in SIMPLE.items():
    for name, (more, inner) in options.items():
        screen('SC-%s-%s' % (tag, name), element(tag, '%s %s' % (attributes, more), inner))
# What every control and view has: one plain view and one switch each with one change.
for name, more in {
    'tag': 'tag="7"', 'hidden': 'hidden="YES"', 'alpha': 'alpha="0.5"', 'enabled': 'enabled="NO"', 'selected': 'selected="YES"',
    'highlighted': 'highlighted="YES"', 'fillFill': None, 'leadingBottom': None, 'interaction': 'userInteractionEnabled="NO"',
    'multipleTouch': 'multipleTouchEnabled="YES"', 'semantic': 'semanticContentAttribute="forceRightToLeft"', 'restoration': 'restorationIdentifier="rest"',
    'custom': 'customClass="MySwitch" customModule="Probe" customModuleProvider="target"', 'customObjC': 'customClass="MySwitch"',
    'preservesMargins': 'preservesSuperviewLayoutMargins="YES"', 'label': 'verifyAmbiguity="off" userLabel="Mine"',
}.items():
    base = CONTROL + ' ' + HUG
    if name == 'fillFill':
        base, more = base.replace('Alignment="center"', 'Alignment="fill"'), ''
    if name == 'leadingBottom':
        base, more = base.replace('HorizontalAlignment="center"', 'HorizontalAlignment="leading"').replace('VerticalAlignment="center"', 'VerticalAlignment="bottom"'), ''
    screen('CV-' + name, element('switch', '%s %s on="YES"' % (base, more)))
ACCESSIBILITY = ('<accessibility key="accessibilityConfiguration" hint="H" identifier="I" label="L" value="V"><accessibilityTraits key="traits" button="YES" '
                 'header="YES"/><bool key="isElement" value="YES"/></accessibility>')
RUNTIME = ('<userDefinedRuntimeAttributes><userDefinedRuntimeAttribute type="number" keyPath="layer.cornerRadius"><integer key="value" value="8"/>'
           '</userDefinedRuntimeAttribute><userDefinedRuntimeAttribute type="string" keyPath="name" value="N"/><userDefinedRuntimeAttribute type="boolean" '
           'keyPath="flag" value="YES"/><userDefinedRuntimeAttribute type="color" keyPath="tone"><color key="value" systemColor="systemRedColor"/>'
           '</userDefinedRuntimeAttribute><userDefinedRuntimeAttribute type="size" keyPath="size"><size key="value" width="1" height="2"/>'
           '</userDefinedRuntimeAttribute><userDefinedRuntimeAttribute type="point" keyPath="point"><point key="value" x="1" y="2"/></userDefinedRuntimeAttribute>'
           '<userDefinedRuntimeAttribute type="rect" keyPath="rect"><rect key="value" x="1" y="2" width="3" height="4"/></userDefinedRuntimeAttribute>'
           '<userDefinedRuntimeAttribute type="number" keyPath="real"><real key="value" value="1.5"/></userDefinedRuntimeAttribute>'
           '<userDefinedRuntimeAttribute type="image" keyPath="picture" value="LaunchLogo"/><userDefinedRuntimeAttribute type="nil" keyPath="none"/>'
           '</userDefinedRuntimeAttributes>')
VIEW = 'contentMode="scaleToFill"'
for name, inner in {'accessibility': ACCESSIBILITY, 'runtime': RUNTIME}.items():
    screen('VW-' + name, element('view', VIEW, BACKGROUND + inner))
    screen('CV-' + name, element('switch', '%s %s on="YES"' % (CONTROL, HUG), inner))
screen('VW-custom', element('view', VIEW + ' customClass="MyView" customModule="Probe" customModuleProvider="target"', BACKGROUND))
screen('VW-customObjC', element('view', VIEW + ' customClass="MyView"', BACKGROUND))
screen('VW-customModule', element('view', VIEW + ' customClass="MyView" customModule="Other"', BACKGROUND))
screen('VW-restoration', element('view', VIEW + ' restorationIdentifier="rest"', BACKGROUND))
screen('VW-layoutMargins', element('view', VIEW, BACKGROUND + '<edgeInsets key="layoutMargins" top="1" left="2" bottom="3" right="4"/>'))
screen('VW-directionalMargins', element('view', VIEW, BACKGROUND + '<directionalEdgeInsets key="directionalLayoutMargins" top="1" leading="2" bottom="3" trailing="4"/>'))
screen('VW-variation', element('view', VIEW, BACKGROUND + '<variation key="heightClass=compact" alpha="0.5"/><variation key="widthClass=regular" hidden="YES"/>'))
screen('VW-variationInstalled', element('view', VIEW, BACKGROUND + '<variation key="default" installed="NO"/>'))

# MARK: Containers
LABEL = ('<label opaque="NO" userInteractionEnabled="NO" contentMode="left" horizontalHuggingPriority="251" verticalHuggingPriority="251" text="%s" '
         'textAlignment="natural" lineBreakMode="tailTruncation" baselineAdjustment="alignBaselines" adjustsFontSizeToFit="NO" ' + FIXED + ' id="%s">\n'
         '<rect key="frame" x="10" y="10" width="42" height="21"/>\n<fontDescription key="fontDescription" type="system" pointSize="17"/>\n'
         '<nil key="textColor"/>\n<nil key="highlightedColor"/>\n</label>\n')
SCROLL = 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill"'
GUIDES = '<viewLayoutGuide key="contentLayoutGuide" id="CLG-00-001"/><viewLayoutGuide key="frameLayoutGuide" id="FLG-00-001"/>'
CONTENT = '<subviews>\n%s</subviews>\n' % (LABEL % ('In', 'LBL-00-001'))


def scroll(attributes='', inner='', content=CONTENT):
    return element('scrollView', SCROLL + ' ' + attributes, content + inner, 'SCR-00-001')


def pin(first, attribute, second, other=None, number=1, more=''):
    return '<constraint firstItem="%s" firstAttribute="%s" secondItem="%s" secondAttribute="%s" %s id="CON-00-%03d"/>' % (
        first, attribute, second, other or attribute, more, number)


variants('SV', scroll, {
    'plain': o(), 'empty': o(content=''),
    'guides': o(inner='<constraints>%s%s%s</constraints>' % (pin('LBL-00-001', 'top', 'CLG-00-001'), pin('LBL-00-001', 'width', 'FLG-00-001', number=2),
                                                             pin('CLG-00-001', 'bottom', 'LBL-00-001', number=3)) + GUIDES),
    'paging': o('pagingEnabled="YES" bounces="NO"'), 'indicators': o('showsHorizontalScrollIndicator="NO" showsVerticalScrollIndicator="NO"'),
    'indicatorStyle': o('indicatorStyle="white"'), 'bounce': o('alwaysBounceVertical="YES" alwaysBounceHorizontal="YES"'),
    'lock': o('directionalLockEnabled="YES" scrollEnabled="NO"'), 'zoom': o('minimumZoomScale="0.5" maximumZoomScale="3" bouncesZoom="NO"'),
    'touches': o('delaysContentTouches="NO" canCancelContentTouches="NO"'), 'dismiss': o('keyboardDismissMode="onDrag"'),
    'adjustment': o('contentInsetAdjustmentBehavior="never"'),
    'insets': o(inner='<inset key="contentInset" minX="1" minY="2" maxX="3" maxY="4"/><inset key="scrollIndicatorInsets" minX="5" minY="6" maxX="7" maxY="8"/>'),
    'contentSize': o(inner='<size key="contentSize" width="500" height="900"/>'),
})
EFFECT = '<blurEffect style="%s"/>'


def effect(inner, content=''):
    view = ('<view key="contentView" opaque="NO" clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="center" insetsLayoutMarginsFromSafeArea="NO" id="EFC-00-001">'
            + rect('0.0', '0.0', 200, 40) + MASK + content + '</view>')
    return element('visualEffectView', 'opaque="NO" contentMode="scaleToFill"', view + inner, 'EFV-00-001')


variants('EF', effect, {
    'regular': o(EFFECT % 'regular'), 'dark': o(EFFECT % 'dark'), 'material': o(EFFECT % 'systemMaterial'), 'content': o(EFFECT % 'regular', CONTENT),
    'vibrancy': o('<vibrancyEffect style="label"><blurEffect style="systemMaterial"/></vibrancyEffect>', CONTENT),
})


# MARK: Bars
def item(attributes, id='ITM-00-001', inner=''):
    return '<barButtonItem %s id="%s">%s</barButtonItem>' % (attributes, id, inner)


SPACE = item('systemItem="flexibleSpace"', 'ITM-00-009')
BARS = {
    'toolbar-items': ('toolbar', '', '<items>%s%s%s</items>' % (item('title="Go"'), SPACE, item('systemItem="add"', 'ITM-00-002'))),
    'toolbar-fixed': ('toolbar', 'barStyle="black" translucent="NO"', '<items>%s%s%s</items>' % (
        item('width="42" systemItem="fixedSpace"'), item('style="done" title="Done"', 'ITM-00-002'), item('image="star" catalog="system"', 'ITM-00-003'))),
    'toolbar-custom': ('toolbar', '', '<items>%s</items>' % item('style="plain"', inner=element(
        'view', 'key="customView" opaque="NO" contentMode="scaleToFill"', '', 'CUS-00-001', fixed=False))),
    'toolbar-options': ('toolbar', '', COLOR % 'barTintColor' + '<items>%s</items>' % item('enabled="NO" title="Off" tag="3" selected="YES"', inner=COLOR % 'tintColor')),
    'navigationBar-item': ('navigationBar', '', '<items><navigationItem title="Title" prompt="P" id="NAV-00-001">%s%s</navigationItem></items>' % (
        item('key="leftBarButtonItem" title="L"'), item('key="rightBarButtonItem" title="R"', 'ITM-00-002'))),
    'navigationBar-large': ('navigationBar', 'largeTitles="YES"', '<items><navigationItem title="Title" largeTitleDisplayMode="always" id="NAV-00-001"/></items>'),
    'navigationBar-lists': ('navigationBar', '', '<items><navigationItem title="Title" leftItemsSupplementBackButton="YES" id="NAV-00-001"><leftBarButtonItems>%s%s'
                            '</leftBarButtonItems><rightBarButtonItems>%s</rightBarButtonItems></navigationItem></items>' % (
                                item('title="A"'), item('title="B"', 'ITM-00-002'), item('title="C"', 'ITM-00-003'))),
    'navigationBar-titleView': ('navigationBar', '', '<items><navigationItem id="NAV-00-001">%s</navigationItem></items>' % element(
        'view', 'key="titleView" contentMode="scaleToFill"', '', 'TTL-00-001', fixed=False)),
    'tabBar-items': ('tabBar', '', '<items><tabBarItem title="A" image="star" catalog="system" id="TAB-00-001"/><tabBarItem systemItem="search" tag="2" id="TAB-00-002"/>'
                     '<tabBarItem title="B" badgeValue="9" image="LaunchLogo" selectedImage="LaunchLogo" id="TAB-00-003"/></items>'),
    'tabBar-tints': ('tabBar', 'barStyle="black" translucent="NO"', COLOR % 'barTintColor' + '<items><tabBarItem title="A" id="TAB-00-001"/></items>'),
}
for name, (tag, attributes, inner) in BARS.items():
    screen('BR-' + name, element(tag, 'opaque="NO" clearsContextBeforeDrawing="NO" contentMode="scaleToFill" ' + attributes, inner))
APPEARANCE = ('<navigationBarAppearance key="standardAppearance"/>', '<navigationBarAppearance key="scrollEdgeAppearance" backgroundImageContentMode="scaleToFill">'
              '%s</navigationBarAppearance>' % (COLOR % 'backgroundColor'))
screen('BR-navigationBar-appearance', element('navigationBar', 'contentMode="scaleToFill"', ''.join(APPEARANCE) + '<items><navigationItem title="T" id="NAV-00-001"/></items>'))


# MARK: Tables and collections
def cell(attributes='style="IBUITableViewCellStyleDefault" reuseIdentifier="Cell"', content='', inner='', id='CEL-00-001', y=50):
    return ('<tableViewCell clipsSubviews="YES" contentMode="scaleToFill" preservesSuperviewLayoutMargins="YES" selectionStyle="default" indentationWidth="10" %s id="%s">'
            '%s<autoresizingMask key="autoresizingMask"/>\n<tableViewCellContentView key="contentView" opaque="NO" clipsSubviews="YES" multipleTouchEnabled="YES" '
            'contentMode="center" preservesSuperviewLayoutMargins="YES" insetsLayoutMarginsFromSafeArea="NO" tableViewCell="%s" id="CCV-%s">%s'
            '<autoresizingMask key="autoresizingMask"/>%s</tableViewCellContentView>%s</tableViewCell>\n' % (
                attributes, id, rect('0.0', y, 393, 44), id, id[4:], rect('0.0', '0.0', 393, 44), content, inner))


def inner_label(key, text, id, more=''):
    return ('<label key="%s" opaque="NO" multipleTouchEnabled="YES" contentMode="left" insetsLayoutMarginsFromSafeArea="NO" text="%s" textAlignment="natural" '
            'lineBreakMode="tailTruncation" baselineAdjustment="alignBaselines" adjustsFontSizeToFit="NO" id="%s">%s<autoresizingMask key="autoresizingMask"/>'
            '<fontDescription key="fontDescription" type="system" pointSize="17"/><nil key="textColor"/><nil key="highlightedColor"/></label>'
            % (key, text, id, rect(16, '0.0', 361, 44)))


BASIC = '<subviews>%s</subviews>' % inner_label('textLabel', 'Title', 'CLB-00-001')
BOTH = '<subviews>%s%s</subviews>' % (inner_label('textLabel', 'Title', 'CLB-00-001'), inner_label('detailTextLabel', 'Detail', 'CLB-00-002'))
TABLE = ('clipsSubviews="YES" contentMode="scaleToFill" alwaysBounceVertical="YES" dataMode="%s" style="%s" separatorStyle="default" rowHeight="-1" '
         'estimatedRowHeight="-1" sectionHeaderHeight="%s" sectionFooterHeight="%s"')


def table(cells='', attributes='', mode='prototypes', style='plain', height='28', inner='', after='', id='TBL-00-001', fixed=True, key=''):
    content = '<prototypes>\n%s</prototypes>\n' % cells if mode == 'prototypes' and cells else cells
    return element('tableView', key + TABLE % (mode, style, height, height) + ' ' + attributes, BACKGROUND + inner + content + after, id,
                   rect('0.0', '0.0', 393, 852), fixed)


def sections(*items):
    return '<sections>%s</sections>' % ''.join('<tableViewSection %s id="SEC-00-%03d"><cells>%s</cells></tableViewSection>' % (attributes, i + 1, cells)
                                               for i, (attributes, cells) in enumerate(items))


variants('TB', table, {
    'empty': o(), 'grouped': o(style='grouped', height='18'), 'insetGrouped': o(style='insetGrouped', height='18'),
    'cellCustom': o(cell('reuseIdentifier="Cell"', CONTENT)), 'cellEmpty': o(cell('')),
    'cellBasic': o(cell('style="IBUITableViewCellStyleDefault" textLabel="CLB-00-001" reuseIdentifier="Cell"', BASIC)),
    'cellRight': o(cell('style="IBUITableViewCellStyleValue1" textLabel="CLB-00-001" detailTextLabel="CLB-00-002" reuseIdentifier="Cell"', BOTH)),
    'cellLeft': o(cell('style="IBUITableViewCellStyleValue2" textLabel="CLB-00-001" detailTextLabel="CLB-00-002" reuseIdentifier="Cell"', BOTH)),
    'cellSubtitle': o(cell('style="IBUITableViewCellStyleSubtitle" textLabel="CLB-00-001" detailTextLabel="CLB-00-002" reuseIdentifier="Cell"', BOTH)),
    'cellAccessory': o(cell('accessoryType="disclosureIndicator" editingAccessoryType="checkmark" reuseIdentifier="Cell"')),
    'cellSelection': o(cell('reuseIdentifier="Cell"').replace('selectionStyle="default"', 'selectionStyle="none"')),
    'cellIndent': o(cell('indentationLevel="2" showsReorderControl="YES" shouldIndentWhileEditing="NO" reuseIdentifier="Cell"')),
    'cellHeight': o(cell('rowHeight="80" reuseIdentifier="Cell"')), 'cellClass': o(cell('reuseIdentifier="Cell" customClass="MyCell" customModule="Probe" customModuleProvider="target"')),
    'cellTwo': o(cell('reuseIdentifier="Cell"') + cell('reuseIdentifier="Other"', id='CEL-00-002', y=94)),
    'cellSeparator': o(cell('reuseIdentifier="Cell"', inner='<inset key="separatorInset" minX="20" minY="0.0" maxX="0.0" maxY="0.0"/>')),
    'separators': o(attributes='allowsMultipleSelection="YES" sectionIndexMinimumDisplayRowCount="3"', inner=COLOR % 'separatorColor' + COLOR % 'sectionIndexColor'),
    'selection': o(attributes='allowsSelection="NO" allowsSelectionDuringEditing="YES" springLoaded="YES"'),
    'header': o(cell('reuseIdentifier="Cell"'), inner=element('view', 'key="tableHeaderView" contentMode="scaleToFill"', '', 'HDR-00-001', fixed=False)
                + element('view', 'key="tableFooterView" contentMode="scaleToFill"', '', 'FTR-00-001', fixed=False)),
})


def table_controller(name, contents, inner=''):
    storyboard(name, scene(controller(inner, tag='tableViewController', view=contents)))


table_controller('TC-prototypes', table(cell('reuseIdentifier="Cell"'), key='key="view" ', fixed=False))
table_controller('TC-static', table(sections(('headerTitle="H" footerTitle="F"', cell(content=BASIC, attributes='style="IBUITableViewCellStyleDefault" textLabel="CLB-00-001"')
                                              + cell('', id='CEL-00-002', y=94)), ('', cell('', id='CEL-00-003', y=138))),
                                    mode='static', style='grouped', height='18', key='key="view" ', fixed=False,
                                    after='<connections><outlet property="dataSource" destination="VC0-00-001" id="OUT-00-001"/>'
                                          '<outlet property="delegate" destination="VC0-00-001" id="OUT-00-002"/></connections>'))
table_controller('TC-refresh', table(key='key="view" ', fixed=False), '<refreshControl key="refreshControl" opaque="NO" multipleTouchEnabled="YES" contentMode="center" '
                 'contentHorizontalAlignment="center" contentVerticalAlignment="center" id="REF-00-001">' + rect('0.0', '0.0', 1000, 1000) + '<autoresizingMask key="autoresizingMask"/></refreshControl>')
FLOW = ('<collectionViewFlowLayout key="collectionViewLayout" minimumLineSpacing="10" minimumInteritemSpacing="10" id="FLW-00-001"><size key="itemSize" width="128" height="128"/>'
        '<size key="headerReferenceSize" width="%s" height="%s"/><size key="footerReferenceSize" width="0.0" height="0.0"/><inset key="sectionInset" minX="0.0" minY="0.0" maxX="0.0" maxY="0.0"/>'
        '</collectionViewFlowLayout>')
COLLECTION_CELL = ('<collectionViewCell opaque="NO" clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="center" reuseIdentifier="Cell" id="CCL-00-001">'
                   + rect(0, 0, 128, 128) + '<autoresizingMask key="autoresizingMask" flexibleMaxX="YES" flexibleMaxY="YES"/>'
                   '<collectionViewCellContentView key="contentView" opaque="NO" clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="center" insetsLayoutMarginsFromSafeArea="NO" id="CCC-00-001">'
                   + rect('0.0', '0.0', 128, 128) + MASK + '%s</collectionViewCellContentView></collectionViewCell>')
REUSABLE = ('<collectionReusableView key="sectionHeaderView" opaque="NO" clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="center" reuseIdentifier="Head" id="CRV-00-001">'
            + rect(0, 0, 393, 50) + '<autoresizingMask key="autoresizingMask" flexibleMaxX="YES" flexibleMaxY="YES"/></collectionReusableView>')


def collection(layout=FLOW % ('0.0', '0.0'), cells='<cells>%s</cells>' % COLLECTION_CELL % '', attributes='', key='', fixed=True):
    return element('collectionView', key + 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill" dataMode="prototypes" ' + attributes,
                   BACKGROUND + layout + cells, 'COL-00-001', rect('0.0', '0.0', 393, 852), fixed)


variants('CL', collection, {
    'plain': o(), 'noCells': o(cells='<cells/>'), 'label': o(cells='<cells>%s</cells>' % COLLECTION_CELL % CONTENT),
    'header': o(FLOW % ('50', '50'), '<cells/>' + REUSABLE),
    'automatic': o((FLOW % ('0.0', '0.0')).replace('id="FLW', 'automaticEstimatedItemSize="YES" id="FLW')),
    'horizontal': o((FLOW % ('0.0', '0.0')).replace('id="FLW', 'scrollDirection="horizontal" id="FLW')),
    'selection': o(attributes='allowsMultipleSelection="YES" prefetchingEnabled="NO"'),
    'customLayout': o('<collectionViewLayout key="collectionViewLayout" id="FLW-00-001" customClass="MyLayout" customModule="Probe" customModuleProvider="target"/>'),
})
storyboard('CL-controller', scene(controller(tag='collectionViewController', view=collection(key='key="view" ', fixed=False))))

# MARK: View controllers
ATTRIBUTES = {
    'title': 'title="Mine"', 'identifier': 'storyboardIdentifier="Main"', 'identifierRestoration': 'restorationIdentifier="R" storyboardIdentifier="Main" useStoryboardIdentifierAsRestorationIdentifier="YES"',
    'custom': 'customClass="ViewController" customModule="Probe" customModuleProvider="target"', 'customObjC': 'customClass="ViewController"',
    'hidesBar': 'hidesBottomBarWhenPushed="YES"', 'presentation': 'modalPresentationStyle="fullScreen" modalTransitionStyle="crossDissolve"',
    'definesContext': 'definesPresentationContext="YES" providesPresentationContextTransitionStyle="YES"', 'modal': 'modalInPresentation="YES"',
    'extendedOpaque': 'extendedLayoutIncludesOpaqueBars="YES" autoresizesArchivedViewToFullSize="NO"', 'adjusts': 'automaticallyAdjustsScrollViewInsets="NO"',
    'wantsFull': 'wantsFullScreenLayout="YES"',
}
for name, attributes in ATTRIBUTES.items():
    screen('VC-' + name, '', attributes=attributes)
for name, inner in {
    'navigationItem': '<navigationItem key="navigationItem" title="T" id="NAV-00-001"/>',
    'navigationItems': '<navigationItem key="navigationItem" title="T" id="NAV-00-001">%s</navigationItem>' % item('key="rightBarButtonItem" systemItem="add"'),
    'tabBarItem': '<tabBarItem key="tabBarItem" title="T" image="star" catalog="system" id="TAB-00-001"/>',
    'toolbarItems': '<toolbarItems>%s%s</toolbarItems>' % (item('title="A"'), SPACE),
    'extendedEdge': '<extendedEdge key="edgesForExtendedLayout"/>', 'extendedEdgeTop': '<extendedEdge key="edgesForExtendedLayout" top="YES"/>',
    'contentSize': '<size key="freeformSize" width="300" height="400"/><simulatedStatusBarMetrics key="simulatedStatusBarMetrics"/>',
    'preferredSize': '<value key="contentSizeForViewInPopover" type="size" width="300" height="400"/>',
    'runtime': RUNTIME,
}.items():
    screen('VC-' + name, '', inner=inner)
storyboard('VC-noView', scene(controller(view='')))
storyboard('VC-notInitial', scene(controller()), initial=None)
storyboard('VC-notInitialIdentifier', scene(controller(attributes='storyboardIdentifier="Main"')), initial=None)
storyboard('VC-layoutGuides', scene(controller(view='<layoutGuides><viewControllerLayoutGuide type="top" id="LGT-00-001"/><viewControllerLayoutGuide type="bottom" id="LGB-00-001"/></layoutGuides>\n'
                                               + root(LABEL % ('In', 'LBL-00-001'), extra='<constraints>%s%s</constraints>' % (
                                                   pin('LBL-00-001', 'top', 'LGT-00-001', 'bottom'), pin('LGB-00-001', 'top', 'LBL-00-001', 'bottom', 2))))))
storyboard('VC-two', scene(controller()), scene(controller(number=2, attributes='storyboardIdentifier="Second"'), 2))
storyboard('VC-placeholder', scene(controller()), scene('<viewControllerPlaceholder storyboardName="Other" referencedIdentifier="Second" id="VC0-00-002" sceneMemberID="viewController"/>\n', 2))


# MARK: Connections
def connections(*items):
    return '<connections>%s</connections>' % ''.join(items)


OUTLET = '<outlet property="button" destination="BTN-00-001" id="OUT-00-001"/>'
ACTION = '<action selector="tap:" destination="VC0-00-001" eventType="touchUpInside" id="ACT-00-001"/>'
BUTTON = button()
screen('CN-outlet', BUTTON, inner=connections(OUTLET))
screen('CN-outletCollection', BUTTON + button(id='BTN-00-002'), inner=connections(
    '<outletCollection property="buttons" destination="BTN-00-001" collectionClass="NSMutableArray" id="OUT-00-001"/>',
    '<outletCollection property="buttons" destination="BTN-00-002" id="OUT-00-002"/>'))
screen('CN-action', button(inner=connections(ACTION)))
screen('CN-actions', button(inner=connections(ACTION, ACTION.replace('touchUpInside', 'touchDown').replace('tap', 'down').replace('ACT-00-001', 'ACT-00-002'))))
screen('CN-actionResponder', button(inner=connections('<action selector="tap:" destination="FR0-00-001" eventType="touchUpInside" id="ACT-00-001"/>')))
screen('CN-outletConstraint', element('view', VIEW, BACKGROUND + '<constraints><constraint firstAttribute="height" constant="40" id="CON-00-001"/></constraints>', 'BOX-00-001'),
       inner=connections('<outlet property="height" destination="CON-00-001" id="OUT-00-001"/>'))
screen('CN-delegate', field(inner='<textInputTraits key="textInputTraits"/>' + connections('<outlet property="delegate" destination="VC0-00-001" id="OUT-00-001"/>')))
screen('CN-barItem', '', inner='<navigationItem key="navigationItem" id="NAV-00-001">%s</navigationItem>' % item(
    'key="rightBarButtonItem" title="A"', inner=connections('<action selector="add:" destination="VC0-00-001" id="ACT-00-001"/>')))
# Interface Builder really writes `pongPress`.
GESTURES = {
    'tap': ('tapGestureRecognizer', ''), 'tapTwice': ('tapGestureRecognizer', 'numberOfTapsRequired="2" cancelsTouchesInView="NO"'), 'pan': ('panGestureRecognizer', 'minimumNumberOfTouches="1" maximumNumberOfTouches="2"'),
    'pinch': ('pinchGestureRecognizer', ''), 'rotation': ('rotationGestureRecognizer', ''), 'swipe': ('swipeGestureRecognizer', 'direction="left"'),
    'longPress': ('pongPressGestureRecognizer', 'allowableMovement="10" minimumPressDuration="0.5"'), 'edge': ('screenEdgePanGestureRecognizer', 'minimumNumberOfTouches="1"'),
}
for name, (tag, attributes) in GESTURES.items():
    screen('GR-' + name, element('view', VIEW, BACKGROUND + connections(
        '<outletCollection property="gestureRecognizers" destination="GES-00-001" appends="YES" id="OUT-00-001"/>'), 'BOX-00-001'),
           objects='<%s %s id="GES-00-001">%s</%s>\n' % (tag, attributes, connections('<action selector="move:" destination="VC0-00-001" id="ACT-00-001"/>'), tag))
screen('OB-extraView', '', objects='<view contentMode="scaleToFill" id="EXT-00-001">%s%s%s</view>\n' % (rect(), MASK, BACKGROUND))
screen('OB-customObject', '', objects='<customObject id="EXT-00-001" customClass="Helper" customModule="Probe" customModuleProvider="target"/>\n',
       inner=connections('<outlet property="helper" destination="EXT-00-001" id="OUT-00-001"/>'))


# MARK: Segues and container controllers
def segue(kind, more='', inner='', destination='VC0-00-002', id='SEG-00-001'):
    return '<segue destination="%s" kind="%s" %s id="%s">%s</segue>' % (destination, kind, more, id, inner)


SECOND = scene(controller(number=2), 2)
for name, contents in {
    'show': segue('show'), 'showIdentifier': segue('show', 'identifier="go"'), 'detail': segue('showDetail'),
    'presentation': segue('presentation', 'modalPresentationStyle="fullScreen" modalTransitionStyle="flipHorizontal"'), 'presentationPlain': segue('presentation'),
    'notAnimated': segue('presentation', 'animates="NO"'), 'custom': segue('custom', 'customClass="MySegue" customModule="Probe" customModuleProvider="target"'),
    'popover': segue('popoverPresentation', 'popoverAnchorView="BTN-00-001"', '<popoverArrowDirection key="popoverArrowDirection" up="YES" down="YES"/>'),
    'action': segue('show', 'destinationCreationSelector="make:"'),
    'push': segue('push'), 'modal': segue('modal'),
}.items():
    storyboard('SG-' + name, scene(controller(view=root(button(inner=connections(contents))))), SECOND)
storyboard('SG-manual', scene(controller(connections(segue('show', 'identifier="go"')))), SECOND)
storyboard('SG-barItem', scene(controller('<navigationItem key="navigationItem" id="NAV-00-001">%s</navigationItem>' % item(
    'key="rightBarButtonItem" title="A"', inner=connections(segue('show'))))), SECOND)
storyboard('SG-cell', scene(controller(tag='tableViewController', view=table(cell('reuseIdentifier="Cell"', inner=connections(segue('show'))), key='key="view" ', fixed=False))), SECOND)
storyboard('SG-accessory', scene(controller(tag='tableViewController', view=table(cell('accessoryType="detailButton" reuseIdentifier="Cell"', inner=connections(
    segue('show', 'trigger="accessoryAction"'))), key='key="view" ', fixed=False))), SECOND)
storyboard('SG-embed', scene(controller(view=root(element('containerView', 'opaque="NO" contentMode="scaleToFill"', connections(segue('embed')), 'CTN-00-001')))), SECOND)
storyboard('SG-unwind', scene(controller()), scene(controller(number=2, view=root(button(inner=connections(
    segue('unwind', 'unwindAction="back:"', destination='EXI-00-002'))), 2)), 2, '<exit id="EXI-00-002" userLabel="Exit" sceneMemberID="exit"/>\n'))
storyboard('SG-reference', scene(controller(view=root(button(inner=connections(segue('show')))))), scene(
    '<viewControllerPlaceholder storyboardName="Other" referencedIdentifier="Second" id="VC0-00-002" sceneMemberID="viewController"/>\n', 2))
storyboard('SG-referenceInitial', scene(controller(view=root(button(inner=connections(segue('show')))))), scene(
    '<viewControllerPlaceholder storyboardName="Other" id="VC0-00-002" sceneMemberID="viewController"/>\n', 2))
NAVBAR = '<navigationBar key="navigationBar" contentMode="scaleToFill" %s id="NBR-00-001">' + rect('0.0', 118, 393, 54) + '<autoresizingMask key="autoresizingMask"/>%s</navigationBar>\n'
TOOLBAR = '<toolbar key="toolbar" opaque="NO" clearsContextBeforeDrawing="NO" contentMode="scaleToFill" id="TBR-00-001">' + rect('0.0', 768, 393, 50) + '<autoresizingMask key="autoresizingMask"/></toolbar>\n'
ROOTED = connections(segue('relationship', 'relationship="rootViewController"'))


def container(tag, inner, attributes='', number=1):
    return scene(controller(inner, number, attributes, tag, ''), number)


storyboard('NC-plain', container('navigationController', NAVBAR % ('', '') + ROOTED), SECOND)
storyboard('NC-toolbar', container('navigationController', NAVBAR % ('', '') + TOOLBAR + ROOTED, 'toolbarHidden="NO"'), SECOND)
storyboard('NC-options', container('navigationController', NAVBAR % ('largeTitles="YES"', COLOR % 'barTintColor') + ROOTED,
                                   'navigationBarHidden="YES" hidesBarsOnSwipe="YES" hidesBarsOnTap="YES" hidesBarsWhenKeyboardAppears="YES" hidesBarsWhenVerticallyCompact="YES"'), SECOND)
storyboard('NC-appearance', container('navigationController', NAVBAR % ('', ''.join(APPEARANCE)) + ROOTED), SECOND)
storyboard('NC-item', container('navigationController', NAVBAR % ('', '') + ROOTED), scene(controller('<navigationItem key="navigationItem" title="Home" id="NAV-00-001"/>', 2), 2))
storyboard('NC-identifier', container('navigationController', NAVBAR % ('', '') + ROOTED, 'storyboardIdentifier="Nav" automaticallyAdjustsScrollViewInsets="NO"'), SECOND)
TABBAR = '<tabBar key="tabBar" contentMode="scaleToFill" insetsLayoutMarginsFromSafeArea="NO" id="TBB-00-001">' + rect('0.0', '0.0', 393, 49) + MASK + '%s</tabBar>\n'
TABS = connections(segue('relationship', 'relationship="viewControllers"'), segue('relationship', 'relationship="viewControllers"', destination='VC0-00-003', id='SEG-00-002'))
TABBED = [scene(controller('<tabBarItem key="tabBarItem" title="%s" image="star" catalog="system" id="TAB-00-%03d"/>' % (t, n), n), n) for n, t in ((2, 'One'), (3, 'Two'))]
storyboard('TA-plain', container('tabBarController', TABBAR % '' + TABS), *TABBED)
storyboard('TA-tint', container('tabBarController', TABBAR % (COLOR % 'barTintColor') + TABS, 'automaticallyAdjustsScrollViewInsets="NO"'), *TABBED)
storyboard('TA-navigation', container('tabBarController', TABBAR % '' + connections(segue('relationship', 'relationship="viewControllers"'))),
           container('navigationController', '<tabBarItem key="tabBarItem" title="Nav" id="TAB-00-001"/>' + NAVBAR % ('', '') + connections(
               segue('relationship', 'relationship="rootViewController"', destination='VC0-00-003', id='SEG-00-002')), number=2), scene(controller(number=3), 3))
SPLIT = connections(segue('relationship', 'relationship="masterViewController"'), segue('relationship', 'relationship="detailViewController"', destination='VC0-00-003', id='SEG-00-002'))
storyboard('SP-classic', container('splitViewController', SPLIT), SECOND, scene(controller(number=3), 3))
storyboard('SP-double', container('splitViewController', SPLIT, 'style="doubleColumn" behavior="tile"'), SECOND, scene(controller(number=3), 3))
storyboard('PG-plain', container('pageViewController', '', 'autoresizesArchivedViewToFullSize="NO" transitionStyle="scroll" navigationOrientation="horizontal" spineLocation="none"'))
storyboard('PG-curl', container('pageViewController', '', 'autoresizesArchivedViewToFullSize="NO" transitionStyle="pageCurl" navigationOrientation="horizontal" spineLocation="min"'))
# What Xcode's own templates start with
storyboard('MA-template', scene(controller(attributes='customClass="ViewController" customModule="Probe" customModuleProvider="target"')))


# MARK: XIBs
def top_view(views='', attributes='', extra='', id='VW0-00-001'):
    return '<view %s contentMode="scaleToFill" id="%s">\n%s\n%s\n<subviews>%s</subviews>\n<viewLayoutGuide key="safeArea" id="SAG-%s"/>\n%s%s</view>\n' % (
        attributes, id, rect('0.0', '0.0', 393, 852), MASK, views, id[4:], BACKGROUND, extra)


OWNED = connections('<outlet property="view" destination="VW0-00-001" id="OUT-00-001"/>')
xib('XB-view', top_view())
xib('XB-owner', top_view(), OWNED, ' customClass="MyController" customModule="Probe" customModuleProvider="target"')
xib('XB-label', top_view(LABEL % ('In', 'LBL-00-001')), OWNED)
xib('XB-button', top_view(button(inner=connections('<action selector="tap:" destination="-1" eventType="touchUpInside" id="ACT-00-001"/>'))), OWNED)
xib('XB-constraints', top_view(element('view', VIEW, BACKGROUND, 'BOX-00-001'), extra='<constraints>%s%s</constraints>' % (
    pin('BOX-00-001', 'top', 'SAG-00-001'), pin('BOX-00-001', 'leading', 'VW0-00-001', number=2))), OWNED)
xib('XB-freeform', top_view(attributes='', extra='<freeformSimulatedSizeMetrics key="simulatedDestinationMetrics"/>'))
xib('XB-custom', top_view(attributes='customClass="MyView" customModule="Probe" customModuleProvider="target"'))
xib('XB-two', top_view() + top_view(id='VW0-00-002'))
xib('XB-cell', cell('reuseIdentifier="Cell"', CONTENT))
xib('XB-cellClass', cell('reuseIdentifier="Cell" customClass="MyCell" customModule="Probe" customModuleProvider="target"', CONTENT,
                         connections('<outlet property="title" destination="LBL-00-001" id="OUT-00-001"/>')))
xib('XB-collectionCell', COLLECTION_CELL % CONTENT)
xib('XB-reusable', REUSABLE.replace('key="sectionHeaderView" ', ''))
xib('XB-gesture', top_view(extra=connections('<outletCollection property="gestureRecognizers" destination="GES-00-001" appends="YES" id="OUT-00-001"/>'))
    + '<tapGestureRecognizer id="GES-00-001"/>')
xib('XB-customObject', top_view() + '<customObject id="EXT-00-001" customClass="Helper"/>')
xib('XB-viewController', '<viewController id="VC0-00-001">%s</viewController>' % top_view(attributes='key="view"'))
xib('XB-empty', '')
print(len(names))
