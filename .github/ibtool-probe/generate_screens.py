#!/usr/bin/env python3
"""Writes the second round of probe documents to screens/: many options at once, every enumeration
value, and screens like those of real apps."""
import os

import generate_controls as probe
from generate_controls import *  # noqa: F403

probe.OUTPUT = os.path.join(HERE, 'screens')
os.makedirs(probe.OUTPUT, exist_ok=True)
NEXT = [0]


def new(prefix='AUT'):
    NEXT[0] += 1
    return '%s-%02d-%03d' % (prefix, NEXT[0] // 1000, NEXT[0] % 1000)


def many(name, tag, base, values, inner='', frame=None):
    """One screen with the same view for each (attributes, content) of `values`."""
    views = []
    for i, value in enumerate(values):
        attributes, content = value if isinstance(value, tuple) else (value, '')
        views.append(element(tag, base + ' ' + attributes, content + inner, new(), frame or rect(20, 20 + 10 * i)))
    screen(name, ''.join(views))


def enum(attribute, *values):
    return ['%s="%s"' % (attribute, v) for v in values]


TRAITS = '<textInputTraits key="textInputTraits"/>'
FONT14 = '<fontDescription key="fontDescription" type="system" pointSize="14"/>'
FIELD = ('opaque="NO" contentMode="scaleToFill" contentHorizontalAlignment="left" contentVerticalAlignment="center" borderStyle="roundedRect" '
         'textAlignment="natural" minimumFontSize="17"')
# Every value of the enumerations.
many('EN-traits', 'textField', FIELD, [('', FONT14 + traits(t)) for t in (
    enum('keyboardType', 'alphabet', 'numbersAndPunctuation', 'URL', 'numberPad', 'phonePad', 'namePhonePad', 'emailAddress', 'decimalPad', 'twitter', 'webSearch',
         'ASCIICapableNumberPad', 'default')
    + enum('returnKeyType', 'go', 'google', 'join', 'next', 'route', 'search', 'send', 'yahoo', 'done', 'emergencyCall', 'continue')
    + enum('autocapitalizationType', 'none', 'words', 'sentences', 'allCharacters') + enum('autocorrectionType', 'default', 'no', 'yes')
    + enum('spellCheckingType', 'default', 'no', 'yes') + enum('keyboardAppearance', 'default', 'alert', 'light')
    + enum('smartDashesType', 'default', 'no', 'yes') + enum('smartInsertDeleteType', 'default', 'no', 'yes') + enum('smartQuotesType', 'default', 'no', 'yes'))])
many('EN-contentType', 'textField', FIELD, [('', FONT14 + traits('textContentType="%s"' % t)) for t in (
    'name', 'name-prefix', 'given-name', 'middle-name', 'family-name', 'name-suffix', 'nickname', 'organization-title', 'organization', 'location',
    'street-address', 'address-line1', 'address-line2', 'address-level2', 'address-level1', 'address-level3', 'country-name', 'postal-code', 'tel', 'url', 'cc-number',
    'username', 'password', 'new-password', 'one-time-code', 'email')])
many('EN-textField', 'textField', FIELD.replace(' textAlignment="natural" minimumFontSize="17"', '').replace(' borderStyle="roundedRect"', ''), [(a, FONT14 + TRAITS) for a in (
    enum('textAlignment', 'left', 'center', 'right', 'justified', 'natural') + enum('clearButtonMode', 'never', 'whileEditing', 'unlessEditing', 'always')
    + enum('borderStyle', 'line', 'bezel', 'roundedRect') + ['minimumFontSize="10"', 'adjustsFontForContentSizeCategory="YES"', 'allowsEditingTextAttributes="YES"'])])
many('EN-alignment', 'switch', 'opaque="NO" contentMode="scaleToFill" on="YES"', [
    'contentHorizontalAlignment="%s" contentVerticalAlignment="%s"' % p for p in (
        ('center', 'center'), ('left', 'top'), ('right', 'bottom'), ('fill', 'fill'), ('leading', 'center'), ('trailing', 'center'))])
many('EN-scrollView', 'scrollView', SCROLL, enum('indicatorStyle', 'default', 'black', 'white') + enum(
    'keyboardDismissMode', 'none', 'onDrag', 'interactive', 'onDragWithAccessory', 'interactiveWithAccessory') + enum(
        'contentInsetAdjustmentBehavior', 'automatic', 'scrollableAxes', 'never', 'always') + ['bouncesVertically="NO"', 'bouncesHorizontally="NO"'])
many('EN-datePicker', 'datePicker', 'contentMode="scaleToFill" contentHorizontalAlignment="center" contentVerticalAlignment="center"', [
    'datePickerMode="%s" minuteInterval="1" style="%s"' % (m, s) for m in ('dateAndTime', 'date', 'time', 'countDownTimer', 'yearAndMonth')
    for s in ('automatic', 'wheels', 'compact', 'inline')] + ['datePickerMode="date" minuteInterval="1"'])
many('EN-activity', 'activityIndicatorView', 'opaque="NO" contentMode="scaleToFill"', enum('style', 'medium', 'large', 'white', 'whiteLarge', 'gray') + [
    'hidesWhenStopped="YES" animating="YES" style="medium"', 'hidden="YES" style="medium"'])
many('EN-effect', 'visualEffectView', 'opaque="NO" contentMode="scaleToFill"', [('', (
    '<view key="contentView" opaque="NO" clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="center" insetsLayoutMarginsFromSafeArea="NO" id="%s">'
    % new('EFC')) + rect('0.0', '0.0', 200, 40) + MASK + '</view>' + e) for e in ['<blurEffect style="%s"/>' % s for s in (
        'extraLight', 'light', 'dark', 'regular', 'prominent', 'systemUltraThinMaterial', 'systemThinMaterial', 'systemMaterial', 'systemThickMaterial',
        'systemChromeMaterial', 'systemUltraThinMaterialLight', 'systemThinMaterialLight', 'systemMaterialLight', 'systemThickMaterialLight',
        'systemChromeMaterialLight', 'systemUltraThinMaterialDark', 'systemThinMaterialDark', 'systemMaterialDark', 'systemThickMaterialDark',
        'systemChromeMaterialDark')] + ['']])
many('EN-vibrancy', 'visualEffectView', 'opaque="NO" contentMode="scaleToFill"', [('', (
    '<view key="contentView" opaque="NO" clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="center" insetsLayoutMarginsFromSafeArea="NO" id="%s">'
    % new('EFC')) + rect('0.0', '0.0', 200, 40) + MASK + '</view><vibrancyEffect%s><blurEffect style="%s"/></vibrancyEffect>' % (s, b)) for s, b in [
        (' style="%s"' % s, 'systemMaterial') for s in ('label', 'secondaryLabel', 'tertiaryLabel', 'quaternaryLabel', 'fill', 'secondaryFill', 'tertiaryFill', 'separator')]
    + [('', 'dark'), ('', 'regular'), ('', 'extraLight')]])
many('EN-button', 'button', CONTROL, [('buttonType="%s" lineBreakMode="%s"' % (t, m), '<state key="normal" title="Button"/>') for t, m in (
    ('system', 'wordWrap'), ('system', 'characterWrap'), ('system', 'clip'), ('system', 'headTruncation'), ('system', 'tailTruncation'), ('custom', 'middleTruncation'),
    ('infoLight', 'middleTruncation'), ('close', 'middleTruncation'))])
STYLES = ('plain', 'gray', 'tinted', 'filled')
CONFIGURED = CONTROL + ' ' + SYSTEM
STATE = '<state key="normal" title="Button"/>'
for style in STYLES:
    many('EB-' + style, 'button', CONFIGURED, [('', STATE + configuration(style, a, i)) for a, i in (
        ('title="A" cornerStyle="fixed"', ''), ('title="A" cornerStyle="small"', ''), ('title="A" cornerStyle="medium"', ''), ('title="A" cornerStyle="large"', ''),
        ('title="A" cornerStyle="capsule"', ''), ('title="A" cornerStyle="dynamic"', ''), ('title="A" buttonSize="mini"', ''), ('title="A" buttonSize="small"', ''),
        ('title="A" buttonSize="medium"', ''), ('title="A" buttonSize="large"', ''), ('title="A" buttonSize="large" cornerStyle="capsule"', ''),
        ('title="A" buttonSize="small" cornerStyle="large"', ''), ('title="A" buttonSize="mini" cornerStyle="medium"', ''), ('title="A" imagePlacement="top" image="star" catalog="system"', ''),
        ('title="A" imagePlacement="bottom" image="LaunchLogo"', ''), ('title="A" imagePlacement="leading" imagePadding="4"', ''),
        ('title="A" titleAlignment="leading"', ''), ('title="A" titleAlignment="trailing"', ''), ('title="A" titleAlignment="automatic"', ''),
        ('image="star" catalog="system"', ''), ('', ''), ('title="A"', '<color key="baseBackgroundColor" systemColor="systemGreenColor"/><color key="baseForegroundColor" name="Brand"/>'
                                                 if False else '<color key="baseBackgroundColor" systemColor="systemGreenColor"/>'),
        ('title="A"', '<backgroundConfiguration key="background" cornerRadius="9"/>'),
        ('title="A"', '<backgroundConfiguration key="background" strokeWidth="2" strokeOutset="1"/>'),
        ('title="A"', '<backgroundConfiguration key="background" image="LaunchLogo" imageContentMode="scaleAspectFill"/>'),
        ('title="A"', '<backgroundConfiguration key="background"><color key="backgroundColor" systemColor="systemGreenColor"/></backgroundConfiguration>'),
        ('title="A"', '<backgroundConfiguration key="background"><visualEffectView key="visualEffect"><blurEffect style="regular"/></visualEffectView></backgroundConfiguration>'),
        ('title="A" subtitle="B" macIdiomStyle="bordered"', ''))])


def attributed(key, *fragments):
    return '<attributedString key="%s">%s</attributedString>' % (key, ''.join(
        '<fragment content="%s"><attributes>%s</attributes></fragment>' % f if f[1] else '<fragment content="%s"/>' % f[0] for f in fragments))


NSFONT = '<font key="NSFont" metaFont="system" size="%s"/>'
PARAGRAPH = '<paragraphStyle key="NSParagraphStyle" alignment="center" lineBreakMode="wordWrapping" baseWritingDirection="natural" lineSpacing="3" tighteningFactorForTruncation="0.0"/>'
TEXTS = {
    'plain': (('Hi', ''),), 'font': (('Hi', NSFONT % 20),), 'bold': (('Hi', '<font key="NSFont" metaFont="systemBold" size="20"/>'),),
    'named': (('Hi', '<font key="NSFont" size="20" name="HelveticaNeue"/>'),), 'color': (('Hi', '<color key="NSColor" systemColor="systemRedColor"/>' + NSFONT % 17),),
    'paragraph': (('Hi', NSFONT % 17 + PARAGRAPH),), 'two': (('Hi ', NSFONT % 17), ('there', '<color key="NSColor" %s/>' % BLUE + NSFONT % 17)),
    'line': (('Hi', NSFONT % 17 + '<integer key="NSUnderline" value="1"/><integer key="NSStrikethrough" value="1"/>'),),
    'kern': (('Hi', '<real key="NSKern" value="2"/>' + NSFONT % 17),), 'link': (('Hi', NSFONT % 17 + '<url key="NSLink" string="https://example.com"/>'),),
}
for name, fragments in TEXTS.items():
    screen('AT-' + name, element('label', 'opaque="NO" userInteractionEnabled="NO" contentMode="left" textAlignment="natural" lineBreakMode="tailTruncation" '
                                 'baselineAdjustment="alignBaselines" adjustsFontSizeToFit="NO"', attributed('attributedText', *fragments)
                                 + '<nil key="highlightedColor"/>', new())
           + element('textField', FIELD, attributed('attributedText', *fragments) + FONT14 + TRAITS, new())
           + element('textView', 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill" textAlignment="natural"',
                     attributed('attributedText', *fragments) + TRAITS, new())
           + element('button', CONFIGURED, '<state key="normal">%s</state>' % attributed('attributedTitle', *fragments), new())
           + element('button', CONFIGURED, STATE + configuration('filled', '', attributed('attributedTitle', *fragments)), new()))

# Text views of several sizes: the content size depends on the text.
VIEWTEXT = 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill" textAlignment="%s"'
many('TX-lengths', 'textView', VIEWTEXT % 'natural', [('', '<string key="text">%s</string>' % t + '<color key="textColor" systemColor="labelColor"/>' + f + TRAITS)
                                                   for t in ('One', 'One\nTwo', 'Lorem ipsum dolor sit er elit lamet, consectetaur cillium adipisicing pecu, sed do eiusmod tempor')
                                                   for f in (FONT14, '<fontDescription key="fontDescription" type="system" pointSize="17"/>',
                                                             '<fontDescription key="fontDescription" style="UICTFontTextStyleBody"/>')], frame=rect(20, 100, 353, 200))
many('EN-textView', 'textView', 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill"', [
    (a, '<string key="text">Hi</string>' + FONT14 + i) for a, i in [(a, TRAITS) for a in enum('textAlignment', 'left', 'center', 'right', 'justified', 'natural')] + [
        ('', TRAITS + '<dataDetectorType key="dataDetectorTypes" %s="YES"/>' % d) for d in (
            'phoneNumber', 'link', 'address', 'calendarEvent', 'shipmentTrackingNumber', 'flightNumber', 'lookupSuggestion', 'money', 'physicalValue')]
    + [('', '<inset key="textContainerInset" minX="1" minY="2" maxX="3" maxY="4"/>' + TRAITS)]])

# As many options as possible at once, for the order of the keys.
ALLVIEW = ('tag="7" alpha="0.5" hidden="YES" multipleTouchEnabled="YES" restorationIdentifier="rest" preservesSuperviewLayoutMargins="YES" '
           'semanticContentAttribute="forceRightToLeft" insetsLayoutMarginsFromSafeArea="NO" clearsContextBeforeDrawing="NO" userInteractionEnabled="NO" '
           'horizontalHuggingPriority="251" verticalCompressionResistancePriority="749" clipsSubviews="YES" ')
VIEWCOLORS = '<color key="backgroundColor" %s/><color key="tintColor" systemColor="systemRedColor"/>' % BLUE
MARGINS = '<edgeInsets key="layoutMargins" top="1" left="2" bottom="3" right="4"/>'
ALLSCROLL = ('indicatorStyle="white" pagingEnabled="YES" bounces="NO" showsHorizontalScrollIndicator="NO" showsVerticalScrollIndicator="NO" alwaysBounceVertical="YES" '
             'alwaysBounceHorizontal="YES" directionalLockEnabled="YES" scrollEnabled="NO" minimumZoomScale="0.5" maximumZoomScale="3" bouncesZoom="NO" '
             'delaysContentTouches="NO" canCancelContentTouches="NO" keyboardDismissMode="onDrag" contentInsetAdjustmentBehavior="never" ')
SCROLLINSETS = ('<inset key="contentInset" minX="1" minY="2" maxX="3" maxY="4"/><inset key="scrollIndicatorInsets" minX="5" minY="6" maxX="7" maxY="8"/>'
                '<size key="contentSize" width="500" height="900"/>')
ALLCONTROL = ('opaque="NO" contentMode="redraw" contentHorizontalAlignment="left" contentVerticalAlignment="bottom" enabled="NO" highlighted="YES" selected="YES" ')
ALLTRAITS = traits('autocapitalizationType="words" autocorrectionType="no" spellCheckingType="yes" keyboardType="emailAddress" keyboardAppearance="alert" returnKeyType="done" '
                   'enablesReturnKeyAutomatically="YES" secureTextEntry="YES" smartDashesType="no" smartInsertDeleteType="yes" smartQuotesType="no" textContentType="email"')
screen('AL-view', element('view', ALLVIEW + 'contentMode="center"', VIEWCOLORS + MARGINS + ACCESSIBILITY + RUNTIME))
screen('AL-switch', element('switch', ALLVIEW + ALLCONTROL + 'on="YES"', VIEWCOLORS + MARGINS + COLOR % 'onTintColor' + COLOR % 'thumbTintColor'))
screen('AL-slider', element('slider', ALLVIEW + ALLCONTROL + 'value="5" minValue="1" maxValue="10" continuous="NO" minimumValueImage="LaunchLogo" maximumValueImage="LaunchLogo"',
                            VIEWCOLORS + COLOR % 'minimumTrackTintColor' + COLOR % 'maximumTrackTintColor' + COLOR % 'thumbTintColor'))
screen('AL-stepper', element('stepper', ALLVIEW + ALLCONTROL + 'value="3" minimumValue="-5" maximumValue="50" stepValue="2" wraps="YES" autorepeat="NO" continuous="NO"', VIEWCOLORS))
screen('AL-button', element('button', ALLVIEW + ALLCONTROL + 'buttonType="system" lineBreakMode="wordWrap" showsTouchWhenHighlighted="YES" reversesTitleShadowWhenHighlighted="YES" '
                            'adjustsImageWhenHighlighted="NO" adjustsImageWhenDisabled="NO" pointerInteraction="YES" showsMenuAsPrimaryAction="YES" changesSelectionAsPrimaryAction="YES"',
                            VIEWCOLORS + '<fontDescription key="fontDescription" type="boldSystem" pointSize="20"/><size key="titleShadowOffset" width="1" height="2"/>'
                            '<inset key="contentEdgeInsets" minX="1" minY="2" maxX="3" maxY="4"/><inset key="titleEdgeInsets" minX="5" minY="6" maxX="7" maxY="8"/>'
                            '<inset key="imageEdgeInsets" minX="9" minY="10" maxX="11" maxY="12"/>'
                            '<state key="normal" title="A" image="star" catalog="system" backgroundImage="LaunchLogo"><color key="titleColor" systemColor="systemRedColor"/>'
                            '<color key="titleShadowColor" %s/><preferredSymbolConfiguration key="preferredSymbolConfiguration" configurationType="pointSize" pointSize="24" weight="bold"/></state>'
                            '<state key="selected" title="B" image="LaunchLogo"/>' % BLUE))
screen('AL-configuration', element('button', CONFIGURED, STATE + configuration(
    'filled', 'image="star.fill" catalog="system" title="A" subtitle="B" cornerStyle="large" buttonSize="large" imagePlacement="top" imagePadding="3" titlePadding="4" titleAlignment="center" '
    'showsActivityIndicator="YES"', '<attributedString key="attributedSubtitle"><fragment content="Sub"/></attributedString>'
    '<directionalEdgeInsets key="contentInsets" top="1" leading="2" bottom="3" trailing="4"/><fontDescription key="titleFontDescription" type="boldSystem" pointSize="20"/>'
    '<fontDescription key="subtitleFontDescription" type="system" pointSize="11"/>'
    '<preferredSymbolConfiguration key="preferredSymbolConfigurationForImage" configurationType="pointSize" pointSize="24"/>'
    '<color key="baseForegroundColor" systemColor="systemRedColor"/><color key="baseBackgroundColor" systemColor="systemGreenColor"/>')))
screen('AL-textField', element('textField', ALLVIEW + ALLCONTROL + 'text="A" placeholder="B" borderStyle="bezel" textAlignment="center" clearsOnBeginEditing="YES" adjustsFontForContentSizeCategory="YES" '
                               'minimumFontSize="10" background="LaunchLogo" disabledBackground="LaunchLogo" clearButtonMode="always" allowsEditingTextAttributes="YES"',
                               VIEWCOLORS + COLOR % 'textColor' + '<fontDescription key="fontDescription" style="UICTFontTextStyleBody"/>' + ALLTRAITS))
screen('AL-textView', element('textView', ALLVIEW + ALLSCROLL + 'editable="NO" selectable="NO" allowsEditingTextAttributes="YES" adjustsFontForContentSizeCategory="YES" textAlignment="center" '
                              'text="Hi"', VIEWCOLORS + COLOR % 'textColor' + '<fontDescription key="fontDescription" style="UICTFontTextStyleBody"/>' + ALLTRAITS
                              + '<dataDetectorType key="dataDetectorTypes" phoneNumber="YES" link="YES"/>' + SCROLLINSETS))
screen('AL-scrollView', element('scrollView', ALLVIEW + ALLSCROLL, VIEWCOLORS + SCROLLINSETS + CONTENT))
screen('AL-searchBar', element('searchBar', ALLVIEW + 'showsCancelButton="YES" showsBookmarkButton="YES" showsSearchResultsButton="YES" searchResultsButtonSelected="YES" searchBarStyle="prominent" '
                               'barStyle="black" translucent="NO" showsScopeBar="YES" text="A" prompt="B" placeholder="C" backgroundImage="LaunchLogo" scopeBarBackgroundImage="LaunchLogo"',
                               VIEWCOLORS + COLOR % 'barTintColor' + '<offsetWrapper key="searchFieldBackgroundPositionAdjustment" horizontal="1" vertical="2"/>' + ALLTRAITS
                               + '<scopeButtonTitles><string>A</string><string>B</string></scopeButtonTitles>'))
screen('AL-segmentedControl', element('segmentedControl', ALLVIEW + ALLCONTROL + 'segmentControlStyle="plain" selectedSegmentIndex="1" momentary="YES" springLoaded="YES" apportionsSegmentWidthsByContent="YES"',
                                      VIEWCOLORS + COLOR % 'selectedSegmentTintColor' + '<segments>%s</segments>' % ''.join('<segment title="%s"/>' % t for t in 'ABCDE')))
screen('AL-datePicker', element('datePicker', ALLVIEW + ALLCONTROL.replace('selected="YES"', '') + 'datePickerMode="date" minuteInterval="5" style="wheels" useCurrentDate="NO" countDownDuration="60" roundsToMinuteInterval="NO"',
                                VIEWCOLORS + '<date key="date" timeIntervalSinceReferenceDate="700000000"/><date key="minimumDate" timeIntervalSinceReferenceDate="600000000"/>'
                                '<date key="maximumDate" timeIntervalSinceReferenceDate="800000000"/><locale key="locale" localeIdentifier="fr_FR"/>'))
screen('AL-tableView', element('tableView', ALLVIEW + ALLSCROLL + 'dataMode="prototypes" style="grouped" separatorStyle="none" rowHeight="50" estimatedRowHeight="60" sectionHeaderHeight="20" '
                               'estimatedSectionHeaderHeight="21" sectionFooterHeight="22" estimatedSectionFooterHeight="23" allowsSelection="NO" allowsMultipleSelection="YES" allowsSelectionDuringEditing="YES" '
                               'allowsMultipleSelectionDuringEditing="YES" springLoaded="YES" sectionIndexMinimumDisplayRowCount="3" contentViewInsetsToSafeArea="NO" prefetchingEnabled="NO" selfSizingInvalidation="enabled" '
                               'fillerRowHeight="5" sectionHeaderTopPadding="6" separatorInsetReference="fromSafeArea"',
                               VIEWCOLORS + ''.join(COLOR % c for c in ('separatorColor', 'sectionIndexColor', 'sectionIndexBackgroundColor', 'sectionIndexTrackingBackgroundColor'))
                               + '<inset key="separatorInset" minX="20" minY="0.0" maxX="7" maxY="0.0"/>' + SCROLLINSETS + '<prototypes>%s</prototypes>' % cell('reuseIdentifier="Cell"')))
screen('AL-collectionView', element('collectionView', ALLVIEW + ALLSCROLL + 'dataMode="prototypes" allowsSelection="NO" allowsMultipleSelection="YES" allowsSelectionDuringEditing="YES" allowsMultipleSelectionDuringEditing="YES" '
                                    'springLoaded="YES" prefetchingEnabled="NO" selfSizingInvalidation="enabled"',
                                    VIEWCOLORS + SCROLLINSETS + '<collectionViewFlowLayout key="collectionViewLayout" scrollDirection="horizontal" minimumLineSpacing="11" minimumInteritemSpacing="12" sectionHeadersPinToVisibleBounds="YES" '
                                    'sectionFootersPinToVisibleBounds="YES" sectionInsetReference="safeArea" id="FLW-00-001"><size key="itemSize" width="50" height="60"/><size key="estimatedItemSize" width="30" height="40"/>'
                                    '<size key="headerReferenceSize" width="10" height="20"/><size key="footerReferenceSize" width="30" height="40"/><inset key="sectionInset" minX="1" minY="2" maxX="3" maxY="4"/>'
                                    '</collectionViewFlowLayout><cells>%s</cells>%s%s' % (COLLECTION_CELL % CONTENT + (COLLECTION_CELL % '').replace('"Cell"', '"Other"').replace('CCL-00-001', 'CCL-00-002').replace('CCC-00-001', 'CCC-00-002'),
                                                                                          REUSABLE, REUSABLE.replace('Header', 'Footer').replace('Head', 'Foot').replace('CRV-00-001', 'CRV-00-002'))))
screen('AL-cell', table(cell(ALLVIEW.replace('clipsSubviews="YES"', '').replace('preservesSuperviewLayoutMargins="YES"', '').replace('horizontalHuggingPriority="251"', '')
                             + 'style="IBUITableViewCellStyleSubtitle" textLabel="CLB-00-001" detailTextLabel="CLB-00-002" imageView="CIM-00-001" accessoryType="detailDisclosureButton" editingAccessoryType="checkmark" indentationLevel="2" showsReorderControl="YES" '
                             'shouldIndentWhileEditing="NO" rowHeight="80" focusStyle="custom" reuseIdentifier="Cell"',
                             BOTH.replace('</subviews>', '<imageView key="imageView" opaque="NO" multipleTouchEnabled="YES" contentMode="scaleAspectFit" insetsLayoutMarginsFromSafeArea="NO" image="star" catalog="system" id="CIM-00-001">'
                                          + rect(16, 0, 20, 44) + '<autoresizingMask key="autoresizingMask"/></imageView></subviews>'),
                             VIEWCOLORS + '<inset key="separatorInset" minX="20" minY="0.0" maxX="0.0" maxY="0.0"/>')))
many('AL-mapView', 'mapView', 'clipsSubviews="YES" multipleTouchEnabled="YES" contentMode="scaleToFill"', [
    'mapType="satellite"', 'mapType="hybrid"', 'mapType="standard" zoomEnabled="NO" scrollEnabled="NO" rotateEnabled="NO" pitchEnabled="NO" showsUserLocation="YES" showsBuildings="NO" showsCompass="NO" '
    'showsScale="YES" showsTraffic="YES" showsPointsOfInterest="NO"'])
screen('AL-webView', element('wkWebView', 'contentMode="scaleToFill" allowsBackForwardNavigationGestures="YES" allowsLinkPreview="NO" customUserAgent="UA"', VIEWCOLORS + '<wkWebViewConfiguration key="configuration" '
                             'suppressesIncrementalRendering="YES" allowsAirPlayForMediaPlayback="NO" allowsInlineMediaPlayback="YES" allowsPictureInPictureMediaPlayback="NO" applicationNameForUserAgent="App">'
                             '<dataDetectorTypes key="dataDetectorTypes" link="YES"/><audiovisualMediaTypes key="mediaTypesRequiringUserActionForPlayback" audio="YES" video="YES"/>'
                             '<wkPreferences key="preferences" minimumFontSize="9" javaScriptCanOpenWindowsAutomatically="NO"/></wkWebViewConfiguration>'))
VCALL = ('title="Mine" storyboardIdentifier="Main" restorationIdentifier="R" customClass="ViewController" hidesBottomBarWhenPushed="YES" modalPresentationStyle="%s" modalTransitionStyle="crossDissolve" '
         'definesPresentationContext="YES" providesPresentationContextTransitionStyle="YES" extendedLayoutIncludesOpaqueBars="YES" autoresizesArchivedViewToFullSize="NO" automaticallyAdjustsScrollViewInsets="NO" '
         'wantsFullScreenLayout="YES"')
VCINNER = ('<extendedEdge key="edgesForExtendedLayout" top="YES" left="YES"/><value key="contentSizeForViewInPopover" type="size" width="300" height="400"/>'
           '<toolbarItems>%s</toolbarItems><navigationItem key="navigationItem" title="T" id="NAV-00-001"/><tabBarItem key="tabBarItem" title="T" id="TAB-00-001"/>' % item('title="A"'))
screen('AL-controller', '', inner=VCINNER, attributes=VCALL % 'pageSheet')
for number, style in enumerate(('formSheet', 'currentContext', 'overFullScreen', 'overCurrentContext', 'popover', 'none', 'automatic'), 1):
    screen('EN-presentation-' + style, '', attributes='modalPresentationStyle="%s" modalTransitionStyle="%s"' % (style, ('coverVertical', 'flipHorizontal', 'partialCurl')[number % 3]))
ALLITEM = ('title="A" image="LaunchLogo" landscapeImagePhone="LaunchLogo" largeContentSizeImage="LaunchLogo" style="done" tag="3" enabled="NO" width="30" selected="YES" springLoaded="YES" changesSelectionAsPrimaryAction="YES" '
           'hidden="YES"')
screen('AL-barItem', element('toolbar', 'opaque="NO" contentMode="scaleToFill"', '<items>%s</items>' % item(ALLITEM, inner=COLOR % 'tintColor' + '<inset key="imageInsets" minX="1" minY="2" maxX="3" maxY="4"/>'
                                                                                                        '<inset key="landscapeImagePhoneInsets" minX="5" minY="6" maxX="7" maxY="8"/>')))
SYSTEMITEMS = ('done', 'cancel', 'edit', 'save', 'add', 'flexibleSpace', 'fixedSpace', 'compose', 'reply', 'action', 'organize', 'bookmarks', 'search', 'refresh', 'stop', 'camera', 'trash', 'play', 'pause',
               'rewind', 'fastForward', 'undo', 'redo', 'pageCurl', 'close', 'writingTools')
screen('EN-barItems', element('toolbar', 'opaque="NO" contentMode="scaleToFill"', '<items>%s</items>' % ''.join(item('systemItem="%s"' % s, new()) for s in SYSTEMITEMS)
                              + ''.join('' for _ in ())))
screen('EN-barStyles', element('toolbar', 'opaque="NO" contentMode="scaleToFill"', '<items>%s</items>' % ''.join(item('style="%s" title="A"' % s, new()) for s in ('plain', 'done', 'bordered', 'prominent'))))
TABITEMS = ('more', 'favorites', 'featured', 'topRated', 'recents', 'contacts', 'history', 'bookmarks', 'search', 'downloads', 'mostRecent', 'mostViewed')
screen('EN-tabItems', element('tabBar', 'opaque="NO" contentMode="scaleToFill"', '<items>%s</items>' % ''.join('<tabBarItem systemItem="%s" id="%s"/>' % (s, new()) for s in TABITEMS)))
screen('AL-tabItem', element('tabBar', 'opaque="NO" contentMode="scaleToFill" itemPositioning="fill" itemWidth="50" itemSpacing="4"', COLOR % 'tintColor' + COLOR % 'unselectedItemTintColor' + COLOR % 'selectedImageTintColor'
                             + '<items><tabBarItem title="A" badgeValue="9" tag="3" enabled="NO" image="LaunchLogo" selectedImage="LaunchLogo" landscapeImage="LaunchLogo" largeContentSizeImage="LaunchLogo" springLoaded="YES" id="%s">'
                               '<color key="badgeColor" systemColor="systemRedColor"/><inset key="imageInsets" minX="1" minY="2" maxX="3" maxY="4"/><offsetWrapper key="titlePositionAdjustment" horizontal="1" vertical="2"/></tabBarItem></items>' % new()))
screen('AL-navigationItem', element('navigationBar', 'contentMode="scaleToFill" barStyle="black" translucent="NO" largeTitles="YES"', COLOR % 'barTintColor' + COLOR % 'tintColor'
                                    + '<textAttributes key="titleTextAttributes"><color key="textColor" systemColor="systemRedColor"/></textAttributes>'
                                    '<textAttributes key="largeTitleTextAttributes"><color key="textColor" systemColor="systemRedColor"/></textAttributes>'
                                    '<items><navigationItem title="T" prompt="P" largeTitle="Large" subtitle="Sub" hidesBackButton="YES" leftItemsSupplementBackButton="YES" largeTitleDisplayMode="never" backButtonTitle="B" backButtonDisplayMode="minimal" style="editor" id="NAV-00-001">'
                                    '%s%s%s</navigationItem></items>' % (item('key="backBarButtonItem" title="Back"', new()), item('key="leftBarButtonItem" title="L"', new()), item('key="rightBarButtonItem" title="R"', new()))))
APPEARED = ('<navigationBarAppearance key="%s"><color key="backgroundColor" systemColor="systemRedColor"/><color key="shadowColor" systemColor="systemGreenColor"/>'
            '<offsetWrapper key="titlePositionAdjustment" horizontal="1" vertical="2"/><textAttributes key="titleTextAttributes"><fontDescription key="fontDescription" type="boldSystem" pointSize="20"/>'
            '<color key="textColor" systemColor="systemRedColor"/></textAttributes><textAttributes key="largeTitleTextAttributes"><color key="textColor" systemColor="systemRedColor"/></textAttributes></navigationBarAppearance>')
screen('AL-appearance', element('navigationBar', 'contentMode="scaleToFill"', ''.join(APPEARED % k for k in ('standardAppearance', 'compactAppearance', 'scrollEdgeAppearance')) + '<items><navigationItem title="T" id="NAV-00-001"/></items>'))
screen('AL-tabAppearance', element('tabBar', 'contentMode="scaleToFill"', '<tabBarAppearance key="standardAppearance" stackedItemPositioning="fill"><color key="backgroundColor" systemColor="systemRedColor"/></tabBarAppearance>'
                                   '<tabBarAppearance key="scrollEdgeAppearance"/><items><tabBarItem title="A" id="TAB-00-001"/></items>'))
screen('AL-stack', element('stackView', ALLVIEW + 'opaque="NO" contentMode="scaleToFill" axis="vertical" distribution="equalSpacing" alignment="center" spacing="8" baselineRelativeArrangement="YES"',
                           '<subviews>%s</subviews>' % element('view', VIEW, BACKGROUND, new(), fixed=True) + VIEWCOLORS + MARGINS))
screen('AL-label', element('label', ALLVIEW + 'opaque="NO" contentMode="left" text="A" enabled="NO" highlighted="YES" textAlignment="center" lineBreakMode="clip" numberOfLines="0" baselineAdjustment="none" minimumScaleFactor="0.5" '
                           'adjustsLetterSpacingToFitWidth="YES" adjustsFontForContentSizeCategory="YES" showsExpansionTextWhenTruncated="YES" preferredMaxLayoutWidth="100"',
                           VIEWCOLORS + '<fontDescription key="fontDescription" style="UICTFontTextStyleBody"/>' + COLOR % 'textColor' + COLOR % 'highlightedColor' + COLOR % 'shadowColor' + '<size key="shadowOffset" width="1" height="2"/>' + ACCESSIBILITY))
screen('AL-imageView', element('imageView', ALLVIEW + 'contentMode="center" image="LaunchLogo" highlightedImage="LaunchLogo" highlighted="YES" adjustsImageSizeForAccessibilityContentSizeCategory="YES" animating="YES" animationDuration="2"', VIEWCOLORS + ACCESSIBILITY))
screen('AL-page', element('pageControl', ALLVIEW + ALLCONTROL + 'hidesForSinglePage="YES" currentPage="1" numberOfPages="4" preferredIndicatorImage="LaunchLogo" allowsContinuousInteraction="NO" backgroundStyle="minimal"', VIEWCOLORS + COLOR % 'pageIndicatorTintColor' + COLOR % 'currentPageIndicatorTintColor')
       + element('progressView', ALLVIEW + 'progress="0.25" progressViewStyle="bar" progressImage="LaunchLogo" trackImage="LaunchLogo"', VIEWCOLORS + COLOR % 'progressTintColor' + COLOR % 'trackTintColor', new())
       + element('activityIndicatorView', ALLVIEW + 'hidesWhenStopped="YES" animating="YES" style="large"', VIEWCOLORS + COLOR % 'color', new()))

# Things views can have that interact with the encoder and the nib's lists.
KEYS = {
    'heightCompact': '<variation key="heightClass=compact" hidden="YES"/>', 'both': '<variation key="heightClass=compact-widthClass=regular" alpha="0.5" hidden="YES"/>',
    'default': '<variation key="default"/>', 'color': '<variation key="heightClass=compact"><color key="backgroundColor" systemColor="systemRedColor"/></variation>',
    'dark': '<variation key="userInterfaceStyle=dark" alpha="0.5"/>', 'margins': '<variation key="widthClass=compact"><edgeInsets key="layoutMargins" top="1" left="2" bottom="3" right="4"/></variation>',
}
for name, variation in KEYS.items():
    screen('VR-' + name, element('view', VIEW, BACKGROUND + variation, 'BOX-00-001'))
screen('VR-label', LABEL.replace('</label>', '<variation key="heightClass=compact"><fontDescription key="fontDescription" type="system" pointSize="10"/></variation><variation key="widthClass=regular" text="Big" numberOfLines="2"/></label>') % ('In', 'LBL-00-001'))
screen('VR-stack', element('stackView', 'opaque="NO" contentMode="scaleToFill" axis="vertical"', '<subviews>%s</subviews><variation key="heightClass=compact" axis="horizontal" spacing="5"/>' % element('view', VIEW, BACKGROUND, new()), 'STK-00-001'))
CONSTRAINED = element('view', VIEW, BACKGROUND + '<constraints><constraint firstAttribute="height" constant="40" id="CON-00-001"/><constraint firstAttribute="width" constant="40" id="CON-00-002"/></constraints>%s', 'BOX-00-001')
screen('VR-constraintConstant', CONSTRAINED.replace('constant="40" id="CON-00-001"/>', 'constant="40" id="CON-00-001"><variation key="heightClass=compact" constant="20"/></constraint>') % '')
screen('VR-constraintsMask', CONSTRAINED % ('<variation key="default"><mask key="constraints"><exclude reference="CON-00-001"/></mask></variation>'
                                            '<variation key="heightClass=compact"><mask key="constraints"><include reference="CON-00-001"/><exclude reference="CON-00-002"/></mask></variation>'))
screen('VR-subviewsMask', element('view', VIEW, '<subviews>%s%s</subviews>' % (element('view', VIEW, BACKGROUND, 'BOX-00-002'), element('view', VIEW, BACKGROUND, 'BOX-00-003')) + BACKGROUND + (
    '<variation key="default"><mask key="subviews"><exclude reference="BOX-00-002"/></mask></variation><variation key="widthClass=regular"><mask key="subviews"><include reference="BOX-00-002"/></mask></variation>'), 'BOX-00-001'))
screen('VR-runtimeOrder', element('switch', CONTROL, RUNTIME, 'SWI-00-001') + element('switch', CONTROL, '', 'SWI-00-002') + element('view', VIEW, BACKGROUND + RUNTIME, 'BOX-00-001') + element('switch', CONTROL, RUNTIME, 'SWI-00-003'))
screen('VR-accessibilityOrder', element('view', VIEW, BACKGROUND + ACCESSIBILITY + '<subviews>%s</subviews>' % element('view', VIEW, BACKGROUND + ACCESSIBILITY, 'BOX-00-004'), 'BOX-00-003')
       + element('view', VIEW, BACKGROUND + '<accessibility key="accessibilityConfiguration" label="Z"/>', 'BOX-00-001') + element('view', VIEW, BACKGROUND + '<accessibility key="accessibilityConfiguration"><accessibilityTraits key="traits" notEnabled="YES" staticText="YES" updatesFrequently="YES"/>'
                 '<bool key="isElement" value="NO"/></accessibility>', 'BOX-00-002'))
TRAITNAMES = ('none', 'button', 'link', 'image', 'selected', 'playsSound', 'keyboardKey', 'staticText', 'summaryElement', 'notEnabled', 'updatesFrequently', 'searchField', 'startsMediaSession', 'adjustable',
              'allowsDirectInteraction', 'causesPageTurn', 'header', 'tabBar')
many('EN-accessibility', 'view', VIEW, [('', BACKGROUND + '<accessibility key="accessibilityConfiguration"><accessibilityTraits key="traits" %s="YES"/></accessibility>' % t) for t in TRAITNAMES])
screen('EN-guides', element('view', VIEW, BACKGROUND + '<constraints>%s</constraints><viewLayoutGuide key="safeArea" id="SAG-00-009"/><viewLayoutGuide key="keyboard" id="KBG-00-001"/>' % (pin('KBG-00-001', 'top', 'SAG-00-009', 'bottom')), 'BOX-00-001'))

# Connections: several of everything.
TWOGESTURES = ''.join('<%s id="GES-00-%03d"><connections>%s</connections></%s>\n' % (t, i, c, t) for i, (t, c) in enumerate((
    ('tapGestureRecognizer', '<action selector="tap:" destination="VC0-00-001" id="GAC-00-001"/>'),
    ('panGestureRecognizer', '<action selector="pan:" destination="VC0-00-001" id="GAC-00-002"/><outlet property="delegate" destination="VC0-00-001" id="GAC-00-003"/>'),
    ('swipeGestureRecognizer', '<segue destination="VC0-00-002" kind="show" id="GAC-00-004"/>')), 1))
COLLECT = '<outletCollection property="gestureRecognizers" destination="GES-00-%03d" appends="YES" id="COL-00-%03d"/>'
BUTTONS = (button(inner=connections(segue('show', 'identifier="a"', id='SEG-00-001'), segue('presentation', 'identifier="b"', id='SEG-00-002').replace('<segue', '<segue'),
                                    '<action selector="tap:" destination="VC0-00-001" eventType="touchUpInside" id="ACT-00-001"/>'))
           + button(id='BTN-00-002', inner=connections(segue('show', 'identifier="c"', id='SEG-00-003'), '<action selector="tap:" destination="VC0-00-001" eventType="touchUpInside" id="ACT-00-002"/>')))
OUTLETS = ('<outlet property="first" destination="BTN-00-001" id="OUT-00-001"/>', '<outlet property="second" destination="BTN-00-002" id="OUT-00-002"/>',
           '<outlet property="box" destination="BOX-00-001" id="OUT-00-003"/>', '<outlet property="nav" destination="NAV-00-001" id="OUT-00-004"/>',
           '<outlet property="tap" destination="GES-00-001" id="OUT-00-005"/>', '<outlet property="Zed" destination="BOX-00-001" id="OUT-00-006"/>', '<outlet property="helper" destination="EXT-00-001" id="OUT-00-007"/>')
SEVERAL = scene(controller('<navigationItem key="navigationItem" title="T" id="NAV-00-001">%s</navigationItem>' % item('key="rightBarButtonItem" title="R"', inner=connections('<outlet property="menuOwner" destination="VC0-00-001" id="OUT-00-010"/>', segue('show', id='SEG-00-005')))
                           + connections(*OUTLETS, segue('show', 'identifier="manual"', id='SEG-00-004')),
                           view=root(BUTTONS + element('view', VIEW, BACKGROUND + connections(COLLECT % (1, 1), COLLECT % (2, 2), COLLECT % (3, 3)), 'BOX-00-001'))),
                objects=TWOGESTURES + '<customObject id="EXT-00-001" customClass="Helper"><connections><outlet property="button" destination="BTN-00-001" id="OUT-00-008"/><outlet property="owner" destination="VC0-00-001" id="OUT-00-009"/></connections></customObject>\n'
                '<view contentMode="scaleToFill" id="EXT-00-002">%s%s%s</view>\n' % (rect(), MASK, BACKGROUND))
storyboard('UP-several', SEVERAL, SECOND)
storyboard('UP-segues', scene(controller(view=root(''.join(button(id='BTN-00-%03d' % i, inner=connections(segue('show', id='SEG-00-%03d' % (14 - i)))) for i in range(1, 13))))), SECOND)
storyboard('UP-events', scene(controller(view=root(element('switch', CONTROL, connections(*(
    '<action selector="%s:" destination="VC0-00-001" eventType="%s" id="%s"/>' % (e, e, new()) for e in (
        'touchDown', 'touchDownRepeat', 'touchDragInside', 'touchDragOutside', 'touchDragEnter', 'touchDragExit', 'touchUpInside', 'touchUpOutside', 'touchCancel', 'valueChanged',
        'primaryActionTriggered', 'menuActionTriggered', 'editingDidBegin', 'editingChanged', 'editingDidEnd', 'editingDidEndOnExit'))))))))
storyboard('UP-ties', scene(controller(view=root(''.join(button(id='BTN-00-%03d' % i, inner=connections(
    '<action selector="tap:" destination="VC0-00-001" eventType="touchUpInside" id="%s"/>' % a)) for i, a in enumerate(('ZZZ-00-001', 'MMM-00-001', 'AAA-00-001', 'QQQ-00-001'), 1))
    + field('delegate', '').replace('delegate', '') + ''.join(element('textField', FIELD, FONT14 + TRAITS + connections('<outlet property="delegate" destination="VC0-00-001" id="%s"/>' % a), 'TXT-00-%03d' % i)
                                                          for i, a in enumerate(('YYY-00-001', 'BBB-00-001', 'NNN-00-001'), 1))))))
CELLSEGUE = connections(segue('show', 'identifier="open"', id='SEG-00-001'), segue('show', 'trigger="accessoryAction"', id='SEG-00-002'))
CELLBUTTON = '<subviews>%s%s%s</subviews>' % (button(inner=connections('<action selector="tap:" destination="VC0-00-001" eventType="touchUpInside" id="ACT-00-001"/>', segue('presentation', id='SEG-00-003'))),
                                              button(id='BTN-00-002', inner=connections('<action selector="tap:" destination="CEL-00-001" eventType="touchUpInside" id="ACT-00-002"/>')), LABEL % ('In', 'LBL-00-001'))
storyboard('UP-cell', scene(controller(tag='tableViewController', view=table(cell('reuseIdentifier="Cell" customClass="MyCell"', CELLBUTTON, connections(
    '<outlet property="label" destination="LBL-00-001" id="OUT-00-001"/>', '<outlet property="button" destination="BTN-00-001" id="OUT-00-002"/>', segue('show', 'identifier="open"', id='SEG-00-001')))
    + cell('reuseIdentifier="Other" accessoryType="detailButton"', id='CEL-00-002', y=94, inner=connections(segue('show', 'trigger="accessoryAction"', id='SEG-00-002'))), key='key="view" ', fixed=False,
    after=connections('<outlet property="dataSource" destination="VC0-00-001" id="OUT-00-003"/>', '<outlet property="delegate" destination="VC0-00-001" id="OUT-00-004"/>')))), SECOND)
storyboard('UP-static', scene(controller(tag='tableViewController', view=table(sections(('headerTitle="H"', cell('id0=""'.replace('id0=""', ''), '<subviews>%s</subviews>' % element('switch', CONTROL, connections(
    '<action selector="flip:" destination="VC0-00-001" eventType="valueChanged" id="ACT-00-001"/>'), 'SWI-00-001'), connections(segue('show', id='SEG-00-001'))) + cell('style="IBUITableViewCellStyleValue1" textLabel="CLB-00-001" detailTextLabel="CLB-00-002"', BOTH, id='CEL-00-002', y=94)),
    ('footerTitle="F"', cell('accessoryType="checkmark"', id='CEL-00-003', y=138))), mode='static', style='grouped', height='18', key='key="view" ', fixed=False,
    after=connections('<outlet property="dataSource" destination="VC0-00-001" id="OUT-00-003"/>', '<outlet property="delegate" destination="VC0-00-001" id="OUT-00-004"/>')),
    inner=connections('<outlet property="flag" destination="SWI-00-001" id="OUT-00-005"/>', '<outlet property="row" destination="CEL-00-002" id="OUT-00-006"/>'))), SECOND)
storyboard('UP-embeds', scene(controller(view=root(''.join(element('containerView', 'opaque="NO" contentMode="scaleToFill"', connections(segue('embed', 'identifier="e%d"' % i, id='SEG-00-%03d' % i, destination='VC0-00-%03d' % (i + 1))), 'CTN-00-%03d' % i,
                                                                                                   rect(0, 100 * i, 393, 100)) for i in (1, 2))), inner=connections('<outlet property="box" destination="CTN-00-001" id="OUT-00-001"/>'))), SECOND, scene(controller(number=3), 3))
screen('OB-several', '', objects='<view contentMode="scaleToFill" id="EXT-00-001">%s%s%s</view>\n<customObject id="EXT-00-002" customClass="Helper"/>\n<label opaque="NO" contentMode="left" text="L" id="EXT-00-003">%s%s</label>\n<customObject id="EXT-00-000"/>\n' % (
    rect(), MASK, BACKGROUND, rect(), FONT14), inner=connections('<outlet property="helper" destination="EXT-00-002" id="OUT-00-001"/>', '<outlet property="panel" destination="EXT-00-001" id="OUT-00-002"/>'))
storyboard('SG-unwindSeveral', scene(controller(view=root(button(inner=connections(segue('show')))))), scene(controller(number=2, inner=connections(segue('unwind', 'identifier="out" unwindAction="leave:"', destination='EXI-00-002', id='SEG-00-009')),
           view=root(button(id='BTN-00-002', inner=connections(segue('unwind', 'identifier="back" unwindAction="back:"', destination='EXI-00-002', id='SEG-00-002'))), 2)), 2, '<exit id="EXI-00-002" userLabel="Exit" sceneMemberID="exit"/>\n'))
storyboard('SG-popoverAll', scene(controller('<navigationItem key="navigationItem" id="NAV-00-001">%s</navigationItem>' % item('key="rightBarButtonItem" title="A"', inner=connections(
    segue('popoverPresentation', 'identifier="p" popoverAnchorBarButtonItem="ITM-00-001"', '<popoverArrowDirection key="popoverArrowDirection" up="YES" down="YES" left="YES" right="YES"/><passthroughViews/>'))))), SECOND)
storyboard('SP-triple', scene(controller(connections(*(segue('relationship', 'relationship="%s"' % r, destination='VC0-00-%03d' % n, id='SEG-00-%03d' % n) for n, r in (
    (2, 'masterViewController'), (3, 'supplementaryViewController'), (4, 'detailViewController')))), tag='splitViewController', view='', attributes='style="tripleColumn" preferredDisplayMode="twoBesideSecondary" primaryBackgroundStyle="sidebar" '
    'minimumPrimaryColumnWidth="200" maximumPrimaryColumnWidth="300" preferredPrimaryColumnWidthFraction="0.3" presentsWithGesture="NO" primaryEdge="trailing" showsSecondaryOnlyButton="YES"')), SECOND, scene(controller(number=3), 3), scene(controller(number=4), 4))
storyboard('SR-search', scene(controller('<searchDisplayController key="searchDisplayController" id="SDC-00-001"/>')) if False else scene(controller(tag='tableViewController', view=table(key='key="view" ', fixed=False), attributes='clearsSelectionOnViewWillAppear="NO"')))
storyboard('SR-glkit', scene(controller(tag='glkViewController', view=root().replace('<view ', '<glkView ').replace('</view>', '</glkView>'), attributes='preferredFramesPerSecond="30"')))
storyboard('SR-avkit', scene(controller(tag='avPlayerViewController', view=None, attributes='videoGravity="AVLayerVideoGravityResizeAspect"')))
storyboard('SR-hosting', scene(controller(tag='hostingController', view='')))

# Screens like those of real apps.
def text_field(id, placeholder, secure=False):
    return element('textField', FIELD.replace('borderStyle="roundedRect"', 'borderStyle="roundedRect" placeholder="%s"' % placeholder),
                   '<constraints><constraint firstAttribute="height" constant="44" id="H%s"/></constraints>' % id[1:] + FONT14 + traits('secureTextEntry="YES"' if secure else 'keyboardType="emailAddress"')
                   + connections('<outlet property="delegate" destination="VC0-00-001" id="D%s"/>' % id[1:]), id, rect(0, 0, 313, 44))


STACK = element('stackView', 'opaque="NO" contentMode="scaleToFill" axis="vertical" alignment="fill" distribution="fill" spacing="12"', '<subviews>%s%s%s</subviews>' % (
    text_field('TXF-00-001', 'Email'), text_field('TXF-00-002', 'Password', True), button(configuration('filled', 'title="Log in"') + STATE, id='BTN-00-001', inner=connections(
        '<action selector="logIn:" destination="VC0-00-001" eventType="touchUpInside" id="ACT-00-001"/>'))), 'STK-00-001', rect(40, 300, 313, 160))
LOGIN = root(LABEL % ('Welcome', 'LBL-00-001') + STACK + element('activityIndicatorView', 'opaque="NO" contentMode="scaleToFill" hidesWhenStopped="YES" style="large"', '', 'ACI-00-001', rect(178, 600, 37, 37)),
             extra='<constraints>%s%s%s%s%s%s%s</constraints>' % (
                 pin('LBL-00-001', 'top', 'SAG-00-001', number=1, more='constant="40"'), pin('LBL-00-001', 'centerX', 'VW0-00-001', number=2), pin('STK-00-001', 'top', 'LBL-00-001', 'bottom', 3, 'constant="24"'),
                 pin('STK-00-001', 'leading', 'SAG-00-001', number=4, more='constant="40"'), pin('SAG-00-001', 'trailing', 'STK-00-001', number=5, more='constant="40"'),
                 pin('ACI-00-001', 'centerX', 'VW0-00-001', number=6), pin('ACI-00-001', 'centerY', 'VW0-00-001', number=7)))
storyboard('RS-login', scene(controller(connections('<outlet property="email" destination="TXF-00-001" id="OUT-00-001"/>', '<outlet property="password" destination="TXF-00-002" id="OUT-00-002"/>',
                                                    '<outlet property="spinner" destination="ACI-00-001" id="OUT-00-003"/>', segue('presentation', 'identifier="home" modalPresentationStyle="fullScreen"')),
                                        attributes='customClass="LoginViewController" customModule="Probe" customModuleProvider="target"', view=LOGIN)), SECOND)
ROW = cell('reuseIdentifier="Row" customClass="RowCell" customModule="Probe" customModuleProvider="target"', '<subviews>%s%s</subviews><constraints>%s%s%s%s</constraints>' % (
    element('imageView', 'clipsSubviews="YES" contentMode="scaleAspectFit" horizontalHuggingPriority="251" verticalHuggingPriority="251" image="LaunchLogo"', '<constraints><constraint firstAttribute="width" constant="30" id="CIW-00-001"/></constraints>', 'CIV-00-001', rect(16, 7, 30, 30)),
    LABEL % ('Name', 'LBL-00-001'), pin('CIV-00-001', 'leading', 'CCV-00-001', 'leadingMargin', 1), pin('CIV-00-001', 'centerY', 'CCV-00-001', number=2),
    pin('LBL-00-001', 'leading', 'CIV-00-001', 'trailing', 3, 'constant="12"'), pin('LBL-00-001', 'centerY', 'CCV-00-001', number=4)), connections(
        '<outlet property="picture" destination="CIV-00-001" id="OUT-00-011"/>', '<outlet property="name" destination="LBL-00-001" id="OUT-00-012"/>', segue('show', 'identifier="detail"', destination='VC0-00-004', id='SEG-00-004')))
LIST = controller('<navigationItem key="navigationItem" title="Items" largeTitleDisplayMode="always" id="NAV-00-003">%s</navigationItem>' % item('key="rightBarButtonItem" systemItem="add"', inner=connections(
    '<action selector="add:" destination="VC0-00-003" id="ACT-00-003"/>')), 3, 'customClass="ListViewController" customModule="Probe" customModuleProvider="target"', 'tableViewController', table(ROW, key='key="view" ', fixed=False, after=connections(
        '<outlet property="dataSource" destination="VC0-00-003" id="OUT-00-003"/>', '<outlet property="delegate" destination="VC0-00-003" id="OUT-00-004"/>')))
TABNAV = container('navigationController', '<tabBarItem key="tabBarItem" title="Items" image="star" catalog="system" id="TAB-00-002"/>' + NAVBAR % ('largeTitles="YES"', '') + connections(
    segue('relationship', 'relationship="rootViewController"', destination='VC0-00-003', id='SEG-00-002')), number=2)
PROFILE = controller('<tabBarItem key="tabBarItem" title="Me" image="person" catalog="system" id="TAB-00-005"/>', 5)
storyboard('RS-tabs', container('tabBarController', TABBAR % '' + connections(segue('relationship', 'relationship="viewControllers"'), segue(
    'relationship', 'relationship="viewControllers"', destination='VC0-00-005', id='SEG-00-006'))), TABNAV, scene(LIST, 3), scene(controller(connections('<outlet property="titleLabel" destination="LBL-00-004" id="OUT-00-020"/>'), 4, 'customClass="DetailViewController" customModule="Probe" customModuleProvider="target"',
    view=root(LABEL % ('Detail', 'LBL-00-004'), 4)), 4), scene(PROFILE, 5))
SCROLLED = scroll('', '<constraints>%s%s%s%s%s</constraints>' % (pin('STK-00-001', 'top', 'CLG-00-001', number=11), pin('STK-00-001', 'leading', 'CLG-00-001', number=12), pin('CLG-00-001', 'trailing', 'STK-00-001', number=13),
                                                                 pin('CLG-00-001', 'bottom', 'STK-00-001', number=14), pin('STK-00-001', 'width', 'FLG-00-001', number=15)) + GUIDES,
                  '<subviews>%s</subviews>' % element('stackView', 'opaque="NO" contentMode="scaleToFill" axis="vertical" spacing="8"', '<subviews>%s%s</subviews>' % (LABEL % ('A', 'LBL-00-001'), LABEL % ('B', 'LBL-00-002')), 'STK-00-001', rect(0, 0, 393, 500)))
storyboard('RS-scroll', scene(controller(view=root(SCROLLED, extra='<constraints>%s%s%s%s</constraints>' % tuple(pin('SCR-00-001', a, 'VW0-00-001' if a != 'top' else 'SAG-00-001', number=i) for i, a in enumerate(('top', 'leading', 'trailing', 'bottom'), 1))))))
storyboard('RS-collection', scene(controller(connections('<outlet property="collection" destination="COL-00-001" id="OUT-00-001"/>'), view=root(collection(cells='<cells>%s</cells>' % (COLLECTION_CELL % CONTENT).replace(
    'reuseIdentifier="Cell"', 'reuseIdentifier="Cell" customClass="PhotoCell" customModule="Probe" customModuleProvider="target"').replace('</collectionViewCell>', connections(
        '<outlet property="label" destination="LBL-00-001" id="OUT-00-002"/>', segue('show', 'identifier="open"')) + '</collectionViewCell>')).replace('</collectionView>', connections(
            '<outlet property="dataSource" destination="VC0-00-001" id="OUT-00-003"/>', '<outlet property="delegate" destination="VC0-00-001" id="OUT-00-004"/>') + '</collectionView>'),
    extra='<constraints>%s%s</constraints>' % (pin('COL-00-001', 'top', 'SAG-00-001'), pin('COL-00-001', 'leading', 'SAG-00-001', number=2))))), SECOND)
storyboard('RS-settings', container('navigationController', NAVBAR % ('', '') + ROOTED), scene(controller('<navigationItem key="navigationItem" title="Settings" id="NAV-00-001"/>', 2, tag='tableViewController', view=table(sections(
    ('headerTitle="General"', cell('style="IBUITableViewCellStyleDefault" textLabel="CLB-00-001" accessoryType="disclosureIndicator"', BASIC, connections(segue('show', destination='VC0-00-003', id='SEG-00-005'))))), mode='static', style='insetGrouped', height='18',
    key='key="view" ', fixed=False, after=connections('<outlet property="dataSource" destination="VC0-00-002" id="OUT-00-003"/>', '<outlet property="delegate" destination="VC0-00-002" id="OUT-00-004"/>'))), 2), scene(controller(number=3), 3))
xib('RX-cell', cell('reuseIdentifier="Row" customClass="RowCell" customModule="Probe" customModuleProvider="target"', '<subviews>%s%s</subviews><constraints>%s%s</constraints>' % (
    LABEL % ('Name', 'LBL-00-001'), button(id='BTN-00-001', inner=connections('<action selector="tap:" destination="CEL-00-001" eventType="touchUpInside" id="ACT-00-001"/>')),
    pin('LBL-00-001', 'leading', 'CCV-00-001', 'leadingMargin'), pin('LBL-00-001', 'centerY', 'CCV-00-001', number=2)), '<viewLayoutGuide key="safeArea" id="SAG-00-001"/>' + connections(
        '<outlet property="name" destination="LBL-00-001" id="OUT-00-001"/>')))
xib('RX-owner', top_view(LABEL % ('In', 'LBL-00-001') + BUTTON) + '<tapGestureRecognizer id="GES-00-001"><connections><action selector="tap:" destination="-1" id="ACT-00-001"/></connections></tapGestureRecognizer>\n<customObject id="EXT-00-001" customClass="Helper"/>\n<viewController id="VC0-00-001"/>',
    connections('<outlet property="view" destination="VW0-00-001" id="OUT-00-001"/>', '<outlet property="label" destination="LBL-00-001" id="OUT-00-002"/>', '<outlet property="contentView" destination="VW0-00-001" id="OUT-00-003"/>'),
    ' customClass="Card" customModule="Probe" customModuleProvider="target"')
xib('RX-navigation', '<navigationController id="VC0-00-001">%s<viewControllers><viewController id="VC0-00-002">%s</viewController></viewControllers></navigationController>' % (NAVBAR % ('', ''), root(number=2)))
xib('RX-window', '<window opaque="NO" clearsContextBeforeDrawing="NO" contentMode="scaleToFill" visibleAtLaunch="YES" id="WIN-00-001">%s%s%s</window>' % (rect('0.0', '0.0', 393, 852), MASK, BACKGROUND))
print(len(names))
