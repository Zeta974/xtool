#!/usr/bin/env python3
"""Writes the third round of probe documents to localized/: storyboards and XIBs in Base.lproj, with and
without the .strings files of their translations."""
import os

import generate_controls as probe
from generate_controls import *  # noqa: F403

ROOT = os.path.join(HERE, 'localized')


def folder(name):
    probe.OUTPUT = os.path.join(ROOT, name)
    os.makedirs(probe.OUTPUT, exist_ok=True)


def strings(name, language, entries):
    folder(language + '.lproj')
    with open(os.path.join(probe.OUTPUT, name + '.strings'), 'w') as file:
        for key, value in entries.items():
            file.write('/* A comment */\n"%s" = "%s";\n\n' % (key, value))


LABELS = LABEL % ('In', 'LBL-00-001') + LABEL % ('Not translated', 'LBL-00-002')
EVERYTHING = (
    LABELS + button() + field('text="Hello" placeholder="Name"') + text_view()
    + element('segmentedControl', CONTROL + ' segmentControlStyle="plain" selectedSegmentIndex="0"', '<segments><segment title="First"/><segment title="Second"/></segments>', 'SEG-00-011')
    + element('searchBar', 'contentMode="redraw" text="A" prompt="B" placeholder="C"', '<textInputTraits key="textInputTraits"/>', 'SCH-00-001')
    + element('button', CONTROL + ' buttonType="system" lineBreakMode="middleTruncation"', configuration(attributes='title="Configured" subtitle="Sub"'), 'BTN-00-011')
    + element('toolbar', 'opaque="NO" contentMode="scaleToFill"', '<items>%s</items>' % item('title="Go"', 'ITM-00-011'), 'TLB-00-001')
    + element('view', 'contentMode="scaleToFill"', '<accessibility key="accessibilityConfiguration" hint="Hint" label="Label"/><userDefinedRuntimeAttributes>'
              '<userDefinedRuntimeAttribute type="string" keyPath="name" value="Text"/></userDefinedRuntimeAttributes>', 'PLN-00-001'))
TRANSLATED = {
    'LBL-00-001.text': 'Dans', 'BTN-00-001.normalTitle': 'Bouton', 'CTL-00-001.normalTitle': 'Bouton', 'TXF-00-001.text': 'Bonjour', 'TXF-00-001.placeholder': 'Nom',
    'TXV-00-001.text': 'Texte', 'SEG-00-011.segmentTitles[0]': 'Un', 'SEG-00-011.segmentTitles[1]': 'Deux', 'SCH-00-001.text': 'a', 'SCH-00-001.prompt': 'b',
    'SCH-00-001.placeholder': 'c', 'BTN-00-011.configuration.title': 'Configuré', 'BTN-00-011.configuration.subtitle': 'Sous', 'ITM-00-011.title': 'Aller',
    'PLN-00-001.ibExternalAccessibilityConfiguration.label': 'Nom', 'PLN-00-001.ibExternalAccessibilityConfiguration.hint': 'Aide',
    'NAV-00-001.title': 'Accueil', 'TAB-00-001.title': 'Un', 'VC0-00-001.title': 'Titre',
}


def documents(suffix):
    storyboard('LO-everything' + suffix, scene(controller(
        '<tabBarItem key="tabBarItem" title="One" id="TAB-00-001"/><navigationItem key="navigationItem" title="Home" id="NAV-00-001"/>', view=root(EVERYTHING), attributes='title="Title"')))
    storyboard('LO-label' + suffix, scene(controller(view=root(LABELS))))
    storyboard('LO-blank' + suffix, scene(controller()))
    screen('LO-table' + suffix, table(cell(content='<subviews>%s</subviews>' % (LABEL % ('In', 'LBL-00-001')))))
    xib('LO-xibEverything' + suffix, top_view(EVERYTHING))
    xib('LO-xibLabel' + suffix, top_view(LABELS))
    xib('LO-xibPlain' + suffix, top_view())


folder('Base.lproj')
documents('')  # no translations at all
documents('One')
documents('Two')
# Which texts are for translation, beyond what the documents of the other rounds show.
PLAIN = 'contentMode="scaleToFill"'
storyboard('TX-title', scene(controller(attributes='title="Title"')))
screen('TX-same', LABEL % ('In', 'LBL-00-001') + LABEL % ('In', 'LBL-00-002') + button('<state key="normal" title="In"/>'))
screen('TX-empty', LABEL % ('', 'LBL-00-001') + button('<state key="normal" title=""/>') + field('text="" placeholder=""'))
screen('TX-identifiers', table(cell('reuseIdentifier="In"', '<subviews>%s</subviews>' % (LABEL % ('In', 'LBL-00-001')))),
       attributes='title="In" storyboardIdentifier="In" restorationIdentifier="In"')
screen('TX-states', button('<state key="normal" title="A"/><state key="disabled" title="B"/><state key="selected" title="C"/><state key="highlighted" title="D"/>'))
screen('TX-lines', element('label', PLAIN + ' numberOfLines="0"', '<string key="text">One\nTwo</string><fontDescription key="fontDescription" type="system" pointSize="17"/>', 'LBL-00-001')
       + button('<state key="normal"><string key="title">One\nTwo</string></state>'))
screen('TX-runtime', element('view', PLAIN, '<userDefinedRuntimeAttributes><userDefinedRuntimeAttribute type="string" keyPath="a" value="Text"/>'
                             '<userDefinedRuntimeAttribute type="localizedString" keyPath="b" value="Other"/></userDefinedRuntimeAttributes>', 'PLN-00-001'))
screen('TX-identifier', element('view', PLAIN, '<accessibility key="accessibilityConfiguration" identifier="I" label="I"/>', 'PLN-00-001'))
folder('en.lproj')
documents('Own')  # localized as a whole, not with strings
for kind in ('everything', 'label', 'blank', 'table', 'xibEverything', 'xibLabel', 'xibPlain'):
    strings('LO-%sOne' % kind, 'fr', TRANSLATED)
    strings('LO-%sTwo' % kind, 'fr', TRANSLATED)
    strings('LO-%sTwo' % kind, 'de', {'LBL-00-001.text': 'Drin'})
