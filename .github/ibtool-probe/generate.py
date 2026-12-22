#!/usr/bin/env python3
"""Writes the label, image view and stack view probe storyboards (one feature each) to storyboards/."""
import os
import random
import re

HERE = os.path.dirname(os.path.abspath(__file__))
DOCUMENT = '''<?xml version="1.0" encoding="UTF-8" standalone="no"?>
<document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" toolsVersion="23504" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES" launchScreen="YES" useTraitCollections="YES" useSafeAreas="YES" colorMatched="YES" initialViewController="VC0-00-001">
    <device id="retina6_12" orientation="portrait" appearance="light"/>
    <dependencies>
        <plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="23506"/>
        <capability name="Image references" minToolsVersion="12.0"/>
        <capability name="Named colors" minToolsVersion="9.0"/>
        <capability name="Safe area layout guides" minToolsVersion="9.0"/>
        <capability name="System colors in document resources" minToolsVersion="11.0"/>
        <capability name="documents saved in the Xcode 8 format" minToolsVersion="8.0"/>
    </dependencies>
    <scenes>
        <scene sceneID="SCN-00-001">
            <objects>
                <viewController id="VC0-00-001" sceneMemberID="viewController">
                    <view key="view" contentMode="scaleToFill" id="VW0-00-001">
                        <rect key="frame" x="0.0" y="0.0" width="393" height="852"/>
                        <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
                        <subviews>
%s
                        </subviews>
                        <viewLayoutGuide key="safeArea" id="SAG-00-001"/>
                        <color key="backgroundColor" systemColor="systemBackgroundColor"/>
%s                    </view>
                </viewController>
                <placeholder placeholderIdentifier="IBFirstResponder" id="FR0-00-001" userLabel="First Responder" sceneMemberID="firstResponder"/>
            </objects>
            <point key="canvasLocation" x="53" y="375"/>
        </scene>
    </scenes>
    <resources>
%s
    </resources>
</document>
'''
SYSTEM_FONT = '<fontDescription key="fontDescription" type="system" pointSize="17"/>'
BLUE = 'red="0.1" green="0.2" blue="0.3" alpha="1" colorSpace="custom" customColorSpace="sRGB"'
written = 0


def write(name, views, constraints=''):
    """`views`: the XML of the root view's subviews."""
    global written
    text = ''.join(views) if isinstance(views, list) else views
    images = []
    for image, system in sorted(set(re.findall(r'(?:image|highlightedImage)="([^"]+)"( catalog="system")?', text))):
        images.append('        <image name="%s"%s width="%s" height="%s"/>'
                      % (image, system, *(('128', '122') if system else ('200', '200'))))
    for color in sorted(set(re.findall(r'<color key="\w+" name="([^"]+)"', text))):
        images.append('        <namedColor name="%s">\n            <color red="0.25" green="0.5" blue="0.75" '
                      'alpha="1" colorSpace="custom" customColorSpace="sRGB"/>\n        </namedColor>' % color)
    for color in sorted(set(re.findall(r'systemColor="([^"]+)"', text)) | {'systemBackgroundColor'}):
        images.append('        <systemColor name="%s">\n            <color white="1" alpha="1" colorSpace="custom" '
                      'customColorSpace="genericGamma22GrayColorSpace"/>\n        </systemColor>' % color)
    if constraints:
        constraints = '<constraints>\n%s\n</constraints>\n' % constraints
    path = os.path.join(HERE, 'storyboards', name + '.storyboard')
    with open(path, 'w') as file:
        file.write(DOCUMENT % (text, constraints, '\n'.join(images)))
    written += 1


def attributes(defaults, changes):
    """Changes an attribute with its value; removes it with None."""
    merged = dict(defaults, **changes)
    return ''.join(' %s="%s"' % (k, v) for k, v in merged.items() if v is not None)


def label(id='LBL-00-001', font=SYSTEM_FONT, inner='', color='<nil key="textColor"/>',
          highlighted='<nil key="highlightedColor"/>', y=100, **changes):
    defaults = dict(opaque='NO', userInteractionEnabled='NO', contentMode='left', horizontalHuggingPriority='251',
                    verticalHuggingPriority='251', text='Hello', textAlignment='natural',
                    lineBreakMode='tailTruncation', baselineAdjustment='alignBaselines', adjustsFontSizeToFit='NO',
                    translatesAutoresizingMaskIntoConstraints='NO')
    return ('<label%s id="%s">\n<rect key="frame" x="20" y="%d" width="42" height="21"/>\n%s%s\n%s\n%s\n</label>\n'
            % (attributes(defaults, changes), id, y, inner, font, color, highlighted))


def image(id='IMG-00-001', inner='', **changes):
    defaults = dict(clipsSubviews='YES', userInteractionEnabled='NO', contentMode='scaleAspectFit',
                    horizontalHuggingPriority='251', verticalHuggingPriority='251', image='star.fill', catalog='system',
                    translatesAutoresizingMaskIntoConstraints='NO')
    return ('<imageView%s id="%s">\n<rect key="frame" x="96" y="326" width="200" height="200"/>\n%s</imageView>\n'
            % (attributes(defaults, changes), id, inner))


def view(id='SUB-00-001', inner='<color key="backgroundColor" systemColor="systemRedColor"/>\n', y=600, **changes):
    defaults = dict(contentMode='scaleToFill', translatesAutoresizingMaskIntoConstraints='NO')
    return ('<view%s id="%s">\n<rect key="frame" x="20" y="%d" width="100" height="100"/>\n%s</view>\n'
            % (attributes(defaults, changes), id, y, inner))


def font(text):
    return '<fontDescription key="fontDescription" %s/>' % text


# Fonts
for i, weight in enumerate(['ultraLight', 'thin', 'light', 'regular', 'medium', 'semibold', 'bold', 'heavy', 'black']):
    write('LF%02d-%s' % (i, weight), label(font=font('type="system" weight="%s" pointSize="20"' % weight)))
write('LF10-boldSystem', label(font=font('type="boldSystem" pointSize="17"')))
write('LF11-italicSystem', label(font=font('type="italicSystem" pointSize="17"')))
write('LF12-fraction', label(font=font('type="system" pointSize="12.5"')))
write('LF13-large', label(font=font('type="system" pointSize="48"')))
for i, style in enumerate(['Title0', 'Title1', 'Title2', 'Title3', 'Headline', 'Subhead', 'Body', 'Callout', 'Footnote',
                           'Caption1', 'Caption2']):
    write('LS%02d-%s' % (i, style), label(font=font('style="UICTFontTextStyle%s"' % style)))
for i, (name, family) in enumerate([('HelveticaNeue', 'Helvetica Neue'), ('HelveticaNeue-Bold', 'Helvetica Neue'),
                                    ('HelveticaNeue-Italic', 'Helvetica Neue'), ('Georgia', 'Georgia'),
                                    ('Georgia-BoldItalic', 'Georgia'), ('Menlo-Regular', 'Menlo'),
                                    ('AvenirNext-DemiBold', 'Avenir Next'), ('AvenirNext-Heavy', 'Avenir Next'),
                                    ('Futura-CondensedExtraBold', 'Futura'), ('MyBrand-Regular', 'My Brand'),
                                    ('MyBrand-Bold', 'My Brand')]):
    write('LC%02d-%s' % (i, name), label(font=font('name="%s" family="%s" pointSize="17"' % (name, family))))

# Label attributes
for i, (name, changes) in enumerate([
    ('left', dict(textAlignment='left')), ('justified', dict(textAlignment='justified')),
    ('clip', dict(lineBreakMode='clip')), ('charWrap', dict(lineBreakMode='characterWrap')),
    ('headTruncation', dict(lineBreakMode='headTruncation')),
    ('middleTruncation', dict(lineBreakMode='middleTruncation')),
    ('lines0', dict(numberOfLines='0')), ('lines0-wrap', dict(numberOfLines='0', lineBreakMode='wordWrap')),
    ('alignCenters', dict(baselineAdjustment='alignCenters')), ('alignNone', dict(baselineAdjustment='none')),
    ('fit-scale', dict(adjustsFontSizeToFit=None, minimumScaleFactor='0.5')),
    ('fit-size', dict(adjustsFontSizeToFit=None, minimumFontSize='9')), ('fit', dict(adjustsFontSizeToFit=None)),
    ('fit-spacing', dict(adjustsLetterSpacingToFitWidth='YES')),
    ('maxWidth', dict(preferredMaxLayoutWidth='100')), ('emptyText', dict(text='')), ('noText', dict(text=None)),
    ('unicode', dict(text='Ça va &amp; 日本 🎉')), ('disabled', dict(enabled='NO')), ('alpha', dict(alpha='0.5')),
    ('hidden', dict(hidden='YES')), ('tag', dict(tag='7')), ('opaque', dict(opaque=None)),
    ('interaction', dict(userInteractionEnabled=None)), ('contentCenter', dict(contentMode='center')),
    ('contentFill', dict(contentMode='scaleToFill')),
    ('hugging', dict(horizontalHuggingPriority='252', verticalHuggingPriority=None)),
    ('noHugging', dict(horizontalHuggingPriority=None, verticalHuggingPriority=None)),
    ('compression', dict(horizontalCompressionResistancePriority='749')),
    ('compressionV', dict(horizontalCompressionResistancePriority='1000', verticalCompressionResistancePriority='700')),
    ('clips', dict(clipsSubviews='YES')), ('rtl', dict(semanticContentAttribute='forceRightToLeft')),
    ('contentSize', dict(adjustsFontForContentSizeCategory='YES')),
    ('translates', dict(translatesAutoresizingMaskIntoConstraints=None, fixedFrame='YES')),
    ('ambiguous', dict(ambiguous='YES', misplaced='YES')),
]):
    write('LA%02d-%s' % (i, name), label(**changes))
write('LB00-multiline', label(text=None, inner='<string key="text">First\nSecond line</string>\n'))
write('LB01-mask', label(inner='<autoresizingMask key="autoresizingMask" flexibleMinX="YES" flexibleMaxX="YES" '
                               'flexibleMinY="YES" flexibleMaxY="YES"/>\n'))
write('LB02-background', label(inner='<color key="backgroundColor" systemColor="systemBlueColor"/>\n'))
write('LB03-highlighted', label(highlighted='<color key="highlightedColor" systemColor="systemBlueColor"/>'))
write('LB04-shadow', label(highlighted='<nil key="highlightedColor"/>\n<color key="shadowColor" '
                                       'systemColor="systemGrayColor"/>\n<size key="shadowOffset" width="1" height="2"/>'))
write('LB05-tint', label(inner='<color key="tintColor" systemColor="systemBlueColor"/>\n'))
write('LB06-darkText', label(color='<color key="textColor" cocoaTouchSystemColor="darkTextColor"/>'))
write('LB07-white', label(color='<color key="textColor" white="1" alpha="1" colorSpace="custom" '
                                'customColorSpace="genericGamma22GrayColorSpace"/>'))
write('LB08-p3', label(color='<color key="textColor" red="1" green="0.2" blue="0.3" alpha="1" colorSpace="custom" '
                             'customColorSpace="displayP3"/>'))
write('LB09-named', label(color='<color key="textColor" name="Brand"/>'))
write('LB10-gray', label(color='<color key="textColor" white="0.333" alpha="0.75" colorSpace="custom" '
                               'customColorSpace="genericGamma22GrayColorSpace"/>'))
write('LB11-calibrated', label(color='<color key="textColor" red="0.2" green="0.4" blue="0.6" alpha="1" '
                                     'colorSpace="calibratedRGB"/>'))

# Several views: sharing of fonts, colors and strings; order; nesting
RED = '<color key="textColor" systemColor="systemRedColor"/>'
write('M00-sameLabels', [label('AAA-00-001', color=RED), label('BBB-00-001', color=RED, y=140)])
write('M01-sameStyle', [label('AAA-00-001', font=font('style="UICTFontTextStyleBody"')),
                        label('BBB-00-001', font=font('style="UICTFontTextStyleBody"'), y=140, text='World')])
write('M02-sizes', [label('AAA-00-001'), label('BBB-00-001', font=font('type="system" pointSize="18"'), y=140),
                    label('CCC-00-001', font=font('type="boldSystem" pointSize="17"'), y=180)])
write('M03-sameImages', [image('AAA-00-001'), image('BBB-00-001'), image('CCC-00-001', image='LaunchLogo', catalog=None),
                         image('DDD-00-001', image='LaunchLogo', catalog=None)])
write('M04-nested', view(inner='<subviews>\n%s</subviews>\n<viewLayoutGuide key="safeArea" id="SAG-00-002"/>\n'
                               '<color key="backgroundColor" systemColor="systemRedColor"/>\n' % label()))
CONSTRAINT = '<constraint firstItem="%s" firstAttribute="%s" secondItem="%s" secondAttribute="%s"%s id="%s"/>'


def edges(a, b, root='VW0-00-001'):
    return '\n'.join([
        CONSTRAINT % (a, 'top', 'SAG-00-001', 'top', ' constant="20"', 'c01-00-001'),
        CONSTRAINT % (a, 'centerX', root, 'centerX', '', 'c02-00-001'),
        CONSTRAINT % (b, 'top', a, 'bottom', ' constant="8"', 'c03-00-001'),
        CONSTRAINT % (b, 'leading', 'SAG-00-001', 'leading', ' constant="16"', 'c04-00-001'),
        CONSTRAINT % ('SAG-00-001', 'trailing', b, 'trailing', ' constant="16"', 'c05-00-001')])


# The document order differs from the order of the ids: which one orders the constraints?
write('M05-labelOrder', [label('ZZZ-00-001'), label('AAA-00-001', y=140)], edges('ZZZ-00-001', 'AAA-00-001'))
write('M06-viewOrder', [view('ZZZ-00-001'), view('AAA-00-001', y=720)], edges('ZZZ-00-001', 'AAA-00-001'))
write('M07-viewOrderCase', [view('b0Z-00-001'), view('Aaa-00-001', y=720)], edges('b0Z-00-001', 'Aaa-00-001'))
COLORS = ['systemRedColor', 'systemGreenColor', 'systemBlueColor', 'systemOrangeColor', 'systemYellowColor',
          'systemPinkColor', 'systemPurpleColor', 'systemTealColor', 'systemIndigoColor', 'systemBrownColor',
          'systemMintColor', 'systemCyanColor', 'systemGrayColor', 'systemGray2Color', 'systemGray3Color',
          'systemGray4Color', 'systemGray5Color', 'systemGray6Color', 'labelColor', 'secondaryLabelColor',
          'tertiaryLabelColor', 'quaternaryLabelColor', 'systemFillColor', 'secondarySystemFillColor',
          'tertiarySystemFillColor', 'quaternarySystemFillColor', 'placeholderTextColor', 'systemBackgroundColor',
          'secondarySystemBackgroundColor', 'tertiarySystemBackgroundColor', 'systemGroupedBackgroundColor',
          'secondarySystemGroupedBackgroundColor', 'tertiarySystemGroupedBackgroundColor', 'separatorColor',
          'opaqueSeparatorColor', 'linkColor', 'darkTextColor', 'lightTextColor', 'tintColor']
BACKGROUND = '<color key="backgroundColor" systemColor="%s"/>\n'
views = [view('C%02d-00-001' % i, BACKGROUND % c) for i, c in enumerate(COLORS)]
write('M08-systemColors', [label()] + views)
write('M09-systemColorsViews', views)
write('M10-customColors', [label()] + [view('C%02d-00-001' % i, '<color key="backgroundColor" %s/>\n' % c) for i, c in enumerate([
    BLUE, 'white="0.5" alpha="1" colorSpace="custom" customColorSpace="genericGamma22GrayColorSpace"',
    'white="0.0" alpha="1" colorSpace="custom" customColorSpace="genericGamma22GrayColorSpace"',
    'white="1" alpha="0.0" colorSpace="custom" customColorSpace="genericGamma22GrayColorSpace"',
    'red="1" green="0.0" blue="0.0" alpha="1" colorSpace="custom" customColorSpace="displayP3"',
    'red="0.123456" green="0.654321" blue="0.999" alpha="0.5" colorSpace="custom" customColorSpace="sRGB"',
    'red="0.0" green="0.0" blue="0.0" alpha="1" colorSpace="custom" customColorSpace="sRGB"', 'name="Brand"'])])

# Image views
for i, mode in enumerate(['redraw', 'scaleAspectFill', 'center', 'top', 'bottom', 'left', 'right', 'topLeft', 'topRight',
                          'bottomLeft', 'bottomRight']):
    write('IM%02d-%s' % (i, mode), image(contentMode=mode))
for i, (name, changes) in enumerate([
    ('noImage', dict(image=None, catalog=None)), ('noClip', dict(clipsSubviews=None)), ('notOpaque', dict(opaque='NO')),
    ('interaction', dict(userInteractionEnabled=None)), ('alpha', dict(alpha='0.5')), ('hidden', dict(hidden='YES')),
    ('highlighted', dict(highlighted='YES')), ('highlightedImage', dict(highlightedImage='LaunchLogo')),
    ('assetHighlighted', dict(image='LaunchLogo', catalog=None, highlightedImage='LaunchLogo2')),
    ('margins', dict(insetsLayoutMarginsFromSafeArea='NO')), ('sizeCategory',
                                                             dict(adjustsImageSizeForAccessibilityContentSizeCategory='YES')),
    ('mirror', dict(image='LaunchLogo', catalog=None, semanticContentAttribute='playback')),
    ('extension', dict(image='logo.png', catalog=None)),
]):
    write('IA%02d-%s' % (i, name), image(**changes))
CONFIGURATION = '<preferredSymbolConfiguration key="preferredSymbolConfiguration" %s/>\n'
for i, config in enumerate(['scale="large"', 'scale="small" weight="light"', 'weight="black"',
                            'configurationType="pointSize" pointSize="30"',
                            'configurationType="pointSize" pointSize="30" scale="medium" weight="ultraLight"',
                            'configurationType="pointSize" pointSize="30" weight="regular" renderingMode="hierarchical"',
                            'configurationType="font" scale="default" weight="semibold"', 'scale="default"']):
    write('IC%02d' % i, image(inner=CONFIGURATION % config))
write('IC10-style', image(inner='<preferredSymbolConfiguration key="preferredSymbolConfiguration" configurationType="font">\n'
                                '<fontDescription key="font" style="UICTFontTextStyleTitle1"/>\n'
                                '</preferredSymbolConfiguration>\n'))
write('IC11-asset', image(image='LaunchLogo', catalog=None, inner=CONFIGURATION % 'scale="large"'))
write('IB00-background', image(inner='<color key="backgroundColor" systemColor="systemBlueColor"/>\n'))
write('IB01-clearBackground', image(inner='<color key="backgroundColor" white="0.0" alpha="0.0" colorSpace="custom" '
                                          'customColorSpace="genericGamma22GrayColorSpace"/>\n'))
write('IB02-reference', image(image=None, catalog=None, inner='<imageReference key="image" image="star" catalog="system" '
                                                              'symbolScale="large" renderingMode="template"/>\n'))

# Plain views with attributes: do these stay with Xcode's own encoder? And next to a label?
for i, (name, changes) in enumerate([
    ('alpha', dict(alpha='0.5')), ('hidden', dict(hidden='YES')), ('clips', dict(clipsSubviews='YES')), ('tag', dict(tag='7')),
    ('contentMode', dict(contentMode='center')), ('interaction', dict(userInteractionEnabled='NO')),
    ('hugging', dict(horizontalHuggingPriority='251')), ('compression', dict(verticalCompressionResistancePriority='749')),
    ('rtl', dict(semanticContentAttribute='forceLeftToRight')), ('clearsNo', dict(clearsContextBeforeDrawing='NO')),
    ('margins', dict(insetsLayoutMarginsFromSafeArea='NO')), ('autoresizesNo', dict(autoresizesSubviews='NO')),
]):
    write('VA%02d-%s' % (i, name), view(**changes))
    write('VB%02d-%s' % (i, name), [label(), view(**changes)])
write('VA20-tint', view(inner='<color key="tintColor" systemColor="systemBlueColor"/>\n'))
write('VB20-tint', [label(), view(inner='<color key="tintColor" systemColor="systemBlueColor"/>\n')])

# Stack views, next in line on launch screens
STACK = ('<stackView opaque="NO" contentMode="scaleToFill"%s translatesAutoresizingMaskIntoConstraints="NO" id="STK-00-001">\n'
         '<rect key="frame" x="20" y="100" width="200" height="200"/>\n<subviews>\n%s</subviews>\n</stackView>\n')
write('K00-plain', STACK % ('', label()))
write('K01-vertical', STACK % (' axis="vertical" distribution="fillEqually" alignment="center" spacing="12"',
                               label('AAA-00-001') + label('BBB-00-001')))
write('K02-views', STACK % (' axis="vertical" alignment="top" spacing="8"', view('AAA-00-001') + view('BBB-00-001')))
# What orders a view's constraints: the kind of item, the document, the second item, the constant?
def constraints(*rows):
    return '\n'.join('<constraint firstItem="%s" firstAttribute="%s"%s id="n%02d-00-001"/>' % (
        first, attribute, rest, i) for i, (first, attribute, rest) in enumerate(rows))


def to(item, attribute, more=''):
    return ' secondItem="%s" secondAttribute="%s"%s' % (item, attribute, more)


ROOT, GUIDE, A, B, A1, GA = 'VW0-00-001', 'SAG-00-001', 'AAA-00-001', 'BBB-00-001', 'CCC-00-001', 'SAG-00-002'
NEST = [view(A, '<subviews>\n%s</subviews>\n<viewLayoutGuide key="safeArea" id="%s"/>\n'
                '<color key="backgroundColor" systemColor="systemRedColor"/>\n' % (view(A1, y=0), GA)), view(B, y=720)]
write('N00-items', NEST, constraints(
    (B, 'top', to(ROOT, 'top')), (A1, 'top', to(ROOT, 'top')), (ROOT, 'top', to(B, 'top')), (GA, 'top', to(ROOT, 'top')),
    (GUIDE, 'top', to(B, 'bottom')), (A, 'top', to(ROOT, 'top'))))
write('N01-itemsReversed', NEST, constraints(
    (A, 'top', to(ROOT, 'top')), (GUIDE, 'top', to(B, 'bottom')), (GA, 'top', to(ROOT, 'top')), (ROOT, 'top', to(B, 'top')),
    (A1, 'top', to(ROOT, 'top')), (B, 'top', to(ROOT, 'top'))))
write('N02-itemsAttributes', NEST, constraints(
    (B, 'centerX', to(ROOT, 'centerX')), (A, 'height', to(B, 'height')), (ROOT, 'bottom', to(B, 'bottom')),
    (ROOT, 'trailing', to(A, 'trailing')), (GUIDE, 'bottom', to(A1, 'bottom')), (A1, 'leading', to(B, 'leading')),
    (A, 'centerY', to(ROOT, 'centerY')), (A1, 'width', to(ROOT, 'width'))))
SECOND = [(A, 'top', to(ROOT, 'top')), (A, 'top', to(GUIDE, 'top')), (A, 'top', to(B, 'bottom')), (A, 'top', to(B, 'top')),
          (A, 'top', to(ROOT, 'centerY'))]
write('N03-second', NEST, constraints(*SECOND))
write('N04-secondReversed', NEST, constraints(*reversed(SECOND)))
write('N03B-secondNested', NEST, constraints((B, 'top', to(ROOT, 'top')), (B, 'top', to(A1, 'top')), (B, 'top', to(A, 'top')),
                                             (B, 'top', to(GA, 'top')), (B, 'top', to(GUIDE, 'top'))))
REST = [(A, 'top', to(ROOT, 'top', more)) for more in [
    ' constant="8"', '', ' constant="-3"', ' relation="greaterThanOrEqual"', ' relation="lessThanOrEqual"',
    ' multiplier="2"', ' priority="500"', ' priority="750" constant="8"', ' relation="greaterThanOrEqual" constant="20"']]
write('N05-rest', NEST, constraints(*REST))
write('N06-restReversed', NEST, constraints(*reversed(REST)))
write('N07-self', [view(A, '<color key="backgroundColor" systemColor="systemRedColor"/>\n<constraints>\n%s\n</constraints>\n'
                        % constraints(*[(A, a, m) for a, m in [
                            ('width', ' constant="80"'), ('width', ' relation="lessThanOrEqual" constant="90"'),
                            ('height', ' secondItem="%s" secondAttribute="width" multiplier="16:9"' % A),
                            ('height', ' constant="50" priority="250"')]]))])
ALL = ['left', 'right', 'top', 'bottom', 'leading', 'trailing', 'width', 'height', 'centerX', 'centerY', 'baseline',
       'firstBaseline', 'leftMargin', 'rightMargin', 'topMargin', 'bottomMargin', 'leadingMargin', 'trailingMargin',
       'centerXWithinMargins', 'centerYWithinMargins']
write('N08-attributes', [label(A), label(B, y=140)], constraints(*[(A, a, to(B, a)) for a in ALL]))
write('N09-attributesViews', NEST, constraints(*[(A, a, to(B, a)) for a in ALL]))
write('N10-margins', [view(A), view(B)], constraints(
    (A, 'leading', to(ROOT, 'leadingMargin')), (ROOT, 'trailingMargin', to(A, 'trailing')),
    (A, 'top', to(GUIDE, 'top', ' constant="8" symbolic="YES"')), (B, 'top', to(A, 'bottom', ' placeholder="YES"')),
    (B, 'leading', to(A, 'leading', ' identifier="Mine"'))))
write('N11-standard', [view(A), view(B)], constraints(
    (B, 'top', to(A, 'bottom', ' constant="8" symbolic="YES"')), (ROOT, 'bottom', to(B, 'bottom', ' constant="20" symbolic="YES"'))))
write('N12-unused', [view(A), view(B, translatesAutoresizingMaskIntoConstraints=None)],
      constraints((A, 'top', to(ROOT, 'top')), (B, 'top', to(ROOT, 'top'))))
write('N13-stack', STACK % (' axis="vertical"', view(A) + view(B)), constraints(
    (B, 'top', to(ROOT, 'top')), ('STK-00-001', 'top', to(ROOT, 'top')), (A, 'top', to(ROOT, 'top'))))
write('N14-nestedConstraints', [view(A, '<subviews>\n%s</subviews>\n<color key="backgroundColor" systemColor="systemRedColor"/>\n'
                                       '<constraints>\n%s\n</constraints>\n' % (
                                           view(A1, y=0) + label('LBL-00-001'), constraints(
                                               ('LBL-00-001', 'centerX', to(A, 'centerX')), (A1, 'top', to(A, 'top')),
                                               (A, 'bottom', to(A1, 'bottom')), ('LBL-00-001', 'top', to(A1, 'bottom'))))),
                                view(B)])
write('N15-clear', view(inner='<color key="backgroundColor" white="0.0" alpha="0.0" colorSpace="custom" '
                              'customColorSpace="genericGamma22GrayColorSpace"/>\n'))
for i, (name, changes) in enumerate([
    ('trailing', ' alignment="trailing" axis="vertical"'), ('bottom', ' alignment="bottom"'), ('firstBaseline', ' alignment="firstBaseline"'),
    ('lastBaseline', ' alignment="lastBaseline"'), ('fillProportionally', ' distribution="fillProportionally"'),
    ('equalSpacing', ' distribution="equalSpacing"'), ('equalCentering', ' distribution="equalCentering"'),
    ('baselineRelative', ' baselineRelativeArrangement="YES"'), ('marginsRelative', ' layoutMarginsRelativeArrangement="YES"'),
    ('hidden', ' hidden="YES" userInteractionEnabled="NO"'),
]):
    write('K1%d-%s' % (i, name), STACK % (changes, label()))
write('K20-background', (STACK % ('', label())).replace(
    '</stackView>', '<color key="backgroundColor" systemColor="systemRedColor"/>\n</stackView>'))
# Every font of iOS: which traits does UIKit give it? (Names iOS doesn't have come out without the 0x80000000 option.)
with open(os.path.join(HERE, 'fonts.txt')) as names:
    fonts = names.read().split()
write('FT-allFonts', [label('F%03d-00-001' % i, font=font('name="%s" family="x" pointSize="17"' % name), text=name)
                      for i, name in enumerate(fonts)])
# The full order of constraints: every pair of items of a three-level tree, many attribute pairs, at once.
D, E, F, GC = 'DDD-00-001', 'EEE-00-001', 'FFF-00-001', 'SAG-00-003'


def container(id, children, guide, y=600):
    return view(id, '<subviews>\n%s</subviews>\n%s<color key="backgroundColor" systemColor="systemRedColor"/>\n' % (
        ''.join(children), '<viewLayoutGuide key="safeArea" id="%s"/>\n' % guide if guide else ''), y=y)


TREE = [container(A, [container(A1, [view(E, y=0)], GC, y=0), view(D, y=0)], GA), view(B, y=720), view(F, y=720)]
PAIRS = [('top', 'top'), ('top', 'bottom'), ('bottom', 'top'), ('leading', 'leading'), ('leading', 'trailing'),
         ('centerY', 'centerY'), ('centerX', 'centerX'), ('width', 'width'), ('height', 'height'), ('width', 'height'),
         ('top', 'centerY'), ('centerY', 'top')]
rows = [(x, a, to(y, b)) for x in (ROOT, GUIDE, A, GA, A1, GC, E, D, B, F) for y in (ROOT, GUIDE, A, GA, A1, GC, E, D, B, F)
        if x != y and {x, y} not in ({ROOT, GUIDE}, {A, GA}, {A1, GC}) for a, b in PAIRS]
write('O00-everyPair', TREE, constraints(*rows))
random.Random(1).shuffle(rows)
write('O01-everyPairShuffled', TREE, constraints(*rows))
rows = [(x, a, to(y, a, more)) for x, y in ((A, ROOT), (A, B), (A, GUIDE), (B, A), (ROOT, A), (GUIDE, A), (E, ROOT), (D, B))
        for a in ('top', 'leading') for more in (
            '', ' constant="5"', ' relation="greaterThanOrEqual"', ' relation="lessThanOrEqual"', ' priority="500"',
            ' priority="750"', ' multiplier="2"', ' identifier="Mine"', ' constant="8" symbolic="YES"')]
random.Random(2).shuffle(rows)
write('O02-rest', TREE, constraints(*rows))
rows = [(x, a, to(y, b)) for x, y in ((A, ROOT), (ROOT, B), (E, ROOT), (E, B), (A, B), (A, GUIDE), (GUIDE, B)) for a in ALL for b in ALL
        if (a == b or (a, b) in [('leading', 'leadingMargin'), ('leadingMargin', 'leading'), ('trailing', 'trailingMargin'),
                                 ('top', 'topMargin'), ('bottomMargin', 'bottom'), ('baseline', 'firstBaseline'),
                                 ('firstBaseline', 'bottom'), ('leading', 'centerX'), ('left', 'right'), ('trailing', 'leading')])
        and not (GUIDE in (x, y) and ('Margin' in a + b or 'aseline' in a + b))]
random.Random(3).shuffle(rows)
write('O03-everyAttribute', TREE, constraints(*rows))
write('O04-marginConstants', TREE, constraints(*[
    (x, a, to(y, b, ' constant="3"')) for x, y in ((A, ROOT), (ROOT, B), (E, B), (E, D), (A, B)) for a, b in [
        (m, n) for e in ('leading', 'trailing', 'top', 'bottom', 'left', 'right') for m, n in (
            (e, e + 'Margin'), (e + 'Margin', e), (e + 'Margin', e + 'Margin'))] + [
        ('centerXWithinMargins', 'centerX'), ('centerY', 'centerYWithinMargins')]]))
write('O05-siblingStack', [STACK % (' axis="vertical"', view(A) + view(B)), view(F)], constraints(
    *[(x, 'top', to(y, 'top')) for x in ('STK-00-001', A, B, F, ROOT) for y in ('STK-00-001', A, B, F, ROOT) if x != y]))

# Everything at once, for the order of the keys; and labels with nothing said about them
EVERY = dict(hidden='YES', tag='7', userInteractionEnabled='NO', alpha='0.7', contentMode='center', clipsSubviews='YES',
             clearsContextBeforeDrawing='NO', horizontalHuggingPriority='100', horizontalCompressionResistancePriority='200',
             insetsLayoutMarginsFromSafeArea='NO', semanticContentAttribute='forceRightToLeft', opaque='YES')
TINT = '<color key="tintColor" systemColor="systemBlueColor"/>\n<color key="backgroundColor" systemColor="systemRedColor"/>\n'
SELF = '<constraints>\n<constraint firstAttribute="width" constant="80" id="w00-00-001"/>\n</constraints>\n'
write('E00-view', view(inner=TINT + SELF, autoresizesSubviews='NO', **EVERY))
write('E01-label', label(
    inner=TINT + SELF, numberOfLines='3', lineBreakMode='clip', baselineAdjustment='alignCenters', adjustsFontSizeToFit=None,
    minimumScaleFactor='0.7', adjustsLetterSpacingToFitWidth='YES', preferredMaxLayoutWidth='100.3', enabled='NO',
    adjustsFontForContentSizeCategory='YES', color=RED,
    highlighted='<color key="highlightedColor" systemColor="systemBlueColor"/>\n<color key="shadowColor" '
                'systemColor="systemGrayColor"/>', **EVERY))
write('E02-image', image(image='LaunchLogo', catalog=None, highlightedImage='LaunchLogo2', highlighted='YES',
                         adjustsImageSizeForAccessibilityContentSizeCategory='YES', inner=TINT + SELF, **EVERY))
write('E03-imageSymbol', image(inner=TINT + SELF + CONFIGURATION % 'configurationType="pointSize" pointSize="40.5" scale="large" weight="thin"',
                               highlighted='YES', adjustsImageSizeForAccessibilityContentSizeCategory='YES', **EVERY))
write('E04-stack', STACK % (attributes(EVERY, dict(opaque=None, contentMode=None)), label()))
write('E05-bareLabel', '<label id="LBL-00-001">\n<rect key="frame" x="20" y="100" width="42" height="21"/>\n%s\n</label>\n' % SYSTEM_FONT)
write('E06-noFont', label(font=''))
write('E07-styleScale', label(font=font('style="UICTFontTextStyleBody"'), adjustsFontSizeToFit=None, minimumScaleFactor='0.5'))
write('E08-styleSize', label(font=font('style="UICTFontTextStyleTitle1"'), adjustsFontSizeToFit=None, minimumFontSize='9'))
write('E09-scaleNoFit', label(minimumScaleFactor='0.5'))
write('E10-scaleAndSize', label(adjustsFontSizeToFit=None, minimumScaleFactor='0.5', minimumFontSize='9'))
write('E11-noMaxWidth', label(preferredMaxLayoutWidth='0.0', minimumScaleFactor='0.0'))
write('E12-original', image(image=None, catalog=None, inner='<imageReference key="image" image="star" catalog="system" '
                                                            'renderingMode="original"/>\n'))
write('E13-assetReference', image(image=None, catalog=None, inner='<imageReference key="image" image="LaunchLogo" '
                                                                  'renderingMode="template"/>\n'))
write('E14-referenceWeight', image(image=None, catalog=None, inner='<imageReference key="image" image="star" catalog="system" '
                                                                   'symbolScale="small" weight="bold" pointSize="30"/>\n'))
write('E16-nestedStack', STACK % (' axis="vertical"', label() + (STACK % ('', view() + image())).replace('STK-00-001', 'STL-00-001')))
write('E17-emptyStack', STACK % ('', ''))
write('E18-customColors', view(inner='<color key="backgroundColor" red="0.2" green="0.4" blue="0.6" alpha="0.35" colorSpace="custom" '
                                     'customColorSpace="displayP3"/>\n'))
print(written, 'storyboards')
# Color conversions, one view per color: the primaries and grays give the matrix and the curves.
RGB = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 1), (0.02, 0.02, 0.02), (0.04, 0.04, 0.04), (0.05, 0.05, 0.05), (0.1, 0.1, 0.1),
       (0.2, 0.2, 0.2), (0.35, 0.35, 0.35), (0.5, 0.5, 0.5), (0.75, 0.75, 0.75), (0.9, 0.9, 0.9), (0.5, 0, 0), (0, 0.5, 0), (0, 0, 0.5),
       (1, 1, 0), (0, 1, 1), (1, 0, 1), (0.2, 0.4, 0.6), (0.9, 0.3, 0.1), (0.05, 0.95, 0.45), (1, 0.2, 0.3), (0.01, 0.5, 0.99),
       (0.93725490196078431, 0.93725490196078431, 0.95686274509803926), (0.12156862745098039, 0.12941176470588237, 0.14117647058823529)]


def swatches(colors):
    return [view('S%02d-00-001' % i, '<color key="backgroundColor" %s/>\n' % c) for i, c in enumerate(colors)]


write('X00-p3', swatches(['red="%r" green="%r" blue="%r" alpha="1" colorSpace="custom" customColorSpace="displayP3"' % c for c in RGB]))
write('X01-calibratedRGB', swatches(['red="%r" green="%r" blue="%r" alpha="1" colorSpace="calibratedRGB"' % c for c in RGB]))
write('X02-calibratedWhite', swatches(['white="%r" alpha="1" colorSpace="calibratedWhite"' % (i / 32) for i in range(33)]))
write('X03-deviceRGB', swatches(['red="%r" green="%r" blue="%r" alpha="1" colorSpace="deviceRGB"' % c for c in RGB[18:]]
                                + ['white="0.4" alpha="1" colorSpace="deviceWhite"', 'white="0.4" alpha="0.5" colorSpace="calibratedWhite"']))
write('X04-adobeRGB', swatches(['red="%r" green="%r" blue="%r" alpha="1" colorSpace="custom" customColorSpace="adobeRGB1998"' % c for c in RGB]))
write('X05-genericRGB', swatches(['red="%r" green="%r" blue="%r" alpha="1" colorSpace="custom" customColorSpace="genericRGB"' % c for c in RGB]))
write('X06-calibratedLabel', [label()] + swatches(['red="%r" green="%r" blue="%r" alpha="0.5" colorSpace="calibratedRGB"' % c for c in RGB]))
# topLeft: UIKit left it out for an image view
write('Y00-topLeft', view(contentMode='topLeft'))
write('Y01-topLeftLabel', label(contentMode='topLeft'))
write('Y02-topLeftView', [label(), view('AAA-00-001', contentMode='topLeft')])
write('Y03-topLeftStack', [STACK % (' contentMode="topLeft"', label())] if 'contentMode' not in STACK else label())


# Which view's constraints come first? It goes by their place on screen: views all over it, in random document order.
def places(seed, count=14, grid=None):
    rng = random.Random(seed)
    ids = ['%s%02d-00-001' % (rng.choice('ABCDEFGHJK'), i) for i in range(count)]
    pick = (lambda limit: rng.choice(grid)) if grid else (lambda limit: rng.randrange(0, limit))
    views, rows = [], []
    for i, name in enumerate(ids):
        views.append(frame(view(name, y=0), pick(300), pick(800), rng.choice([20, 50, 93, 200]), rng.choice([20, 52, 100, 300])))
        rows.append((name, 'top', to(ROOT, 'top')))
    rows.append((GUIDE, 'bottom', to(ids[0], 'bottom')))
    nested = [view(name + 'n', y=0).replace(name + 'n', 'N%02d-00-001' % i) for i, name in enumerate(ids[:3])]
    for i, inner in enumerate(nested):
        views[i] = views[i].replace('<color', '<subviews>\n%s</subviews>\n<color' % frame(inner, pick(100), pick(200), 30, 30), 1)
        rows.append(('N%02d-00-001' % i, 'top', to(ROOT, 'top')))
    rng.shuffle(rows)
    return ids, views, rows


def frame(text, x, y, width, height):
    return re.sub(r'<rect key="frame"[^>]*/>', '<rect key="frame" x="%d" y="%d" width="%d" height="%d"/>' % (x, y, width, height), text, count=1)


for seed in range(4):
    write('G0%d-places' % seed, places(seed)[1], constraints(*places(seed)[2]))
for seed in range(4, 8):
    ids, views, rows = places(seed, grid=[0, 10, 11, 14, 20, 59])
    write('G0%d-placesClose' % seed, views, constraints(*rows))
for seed in range(8, 12):
    ids, views, _ = places(seed)
    rows = [(ids[4], a, to(other, b)) for other in ids[5:] + ids[:4] + [GUIDE] for a, b in (
        ('top', 'top'), ('leading', 'leading'), ('width', 'width'), ('height', 'height'), ('bottom', 'top'), ('centerX', 'centerX'))]
    random.Random(seed).shuffle(rows)
    write('G%02d-others' % seed, views, constraints(*rows))
# A nested view's own safe area guide, used by its own constraints
OWN = view(A, '<subviews>\n%s</subviews>\n<viewLayoutGuide key="safeArea" id="%s"/>\n<color key="backgroundColor" '
              'systemColor="systemRedColor"/>\n<constraints>\n%s\n</constraints>\n' % (
                  view(A1, y=0), GA, constraints((A1, 'top', to(GA, 'top')), (A1, 'leading', to(A, 'leading')))))
write('H00-ownGuide', OWN)
write('H01-ownGuideLabel', [OWN, label()])
write('H02-ownGuideOuter', [OWN, view(B, y=720)], constraints((GA, 'bottom', to(B, 'top')), (GUIDE, 'top', to(B, 'bottom'))).replace('id="n0', 'id="m0'))
write('H03-marginMultiplier', [view(A), view(B)], constraints(
    (A, 'leading', to(ROOT, 'leadingMargin', ' multiplier="2" constant="3"')), (B, 'trailingMargin', to(A, 'trailing', ' multiplier="0.5"'))))
write('H04-stackMargins', STACK % ('', label()), constraints(
    ('STK-00-001', 'leadingMargin', to(ROOT, 'leading')), ('STK-00-001', 'top', to(ROOT, 'topMargin', ' constant="-8"'))))
# UIKit's encoder with a deep tree: which view holds each constraint, and in what order
rows = [(x, a, to(y, b)) for x in (ROOT, GUIDE, A, GA, A1, GC, E, D, B, F) for y in (ROOT, GUIDE, A, GA, A1, GC, E, D, B, F)
        if x != y and {x, y} not in ({ROOT, GUIDE}, {A, GA}, {A1, GC}) for a, b in PAIRS[:4]]
random.Random(6).shuffle(rows)
write('O06-treeLabel', TREE + [label()], constraints(*rows))
write('O07-treeLabelFew', TREE + [label()], constraints(*rows[:25]))
write('O08-treeFew', TREE, constraints(*rows[:25]))
write('O09-declaredInside', [view(A, '<subviews>\n%s</subviews>\n<color key="backgroundColor" systemColor="systemRedColor"/>\n<constraints>\n%s\n'
                                     '</constraints>\n' % (
                                         view(A1, y=0) + view(D, y=20), constraints((A1, 'top', to(D, 'top')), (D, 'leading', to(A1, 'leading')),
                                                                                    (A1, 'leading', to(A, 'leading'))))), label()],
      constraints((A1, 'centerX', to(D, 'centerX')), (A, 'top', to(ROOT, 'top')), (D, 'bottom', to(A, 'bottom'))).replace('id="n0', 'id="m0'))
write('O10-identifier', [view(A)], constraints(
    (A, 'top', to(ROOT, 'top', ' constant="8" priority="500" identifier="Mine"')),
    (A, 'leading', to(ROOT, 'leading', ' constant="8" priority="500" symbolic="YES" identifier="Mine"')),
    (A, 'bottom', to(ROOT, 'bottom', ' relation="lessThanOrEqual" multiplier="0.3" constant="-8.1" priority="501"'))))
# When is an image view opaque?
for i, (name, inner, changes) in enumerate([
    ('tint', '<color key="tintColor" systemColor="systemBlueColor"/>\n', {}), ('clearsNo', '', dict(clearsContextBeforeDrawing='NO')),
    ('insets', '', dict(insetsLayoutMarginsFromSafeArea='NO')), ('opaque', '', dict(opaque='YES')), ('constraint', SELF, {}),
    ('compression', '', dict(horizontalCompressionResistancePriority='200')), ('interaction', '', dict(userInteractionEnabled='YES')),
    ('tag', '', dict(tag='7')), ('alphaHidden', '', dict(alpha='0.7', hidden='YES')),
    ('tintBackground', TINT, {}), ('clips', '', dict(clipsSubviews='YES', contentMode='center')),
]):
    write('IO%02d-%s' % (i, name), image(inner=inner, **changes))
    write('IP%02d-%s' % (i, name), image(image='LaunchLogo', catalog=None, inner=inner, **changes))
write('IP20-original', image(image=None, catalog=None, inner='<imageReference key="image" image="LaunchLogo" renderingMode="original"/>\n'))
write('IP21-templateSystem', image(image=None, catalog=None, inner='<imageReference key="image" image="star" catalog="system" '
                                                                      'renderingMode="template"/>\n'))
# How UILabel rounds the minimum font size
for i, (size, scale) in enumerate([('17', '0.75'), ('17', '0.61'), ('17', '0.6'), ('17', '0.33'), ('20', '0.52'), ('13', '0.9'), ('17', '0.68'),
                                   ('17', '0.7'), ('15', '0.35'), ('16.5', '0.5')]):
    write('LM%02d' % i, label(font=font('type="system" pointSize="%s"' % size), adjustsFontSizeToFit=None, minimumScaleFactor=scale))
for i, size in enumerate(['9.3', '10.25', '11.9', '8.75']):
    write('LN%02d' % i, label(adjustsFontSizeToFit=None, minimumFontSize=size))
# Constraints that tie on everything else go by their ids: with or without case, digits and dashes?
write('J00-idOrder', [view(A), view('bbb-00-001', y=600), view('BBC-00-001', y=600)], ''.join(
    '<constraint firstItem="%s" firstAttribute="top" secondItem="%s" secondAttribute="top" constant="%d" id="%s"/>\n' % (item, ROOT, i + 1, name)
    for i, (item, name) in enumerate([(A, n) for n in ('bcD-e1-xyz', 'Bcd-E1-xyz', 'BCd-e1-xYz', 'aaa-00-001', 'Zaa-00-001', '0aa-00-001', '10a-00-001', '9aa-00-001',
                                                       'a0a-00-001', 'aZa-00-001', 'aza-00-001')] + [('bbb-00-001', 'qqq-00-001'), ('BBC-00-001', 'qqr-00-001')])))
