#!/usr/bin/env python3
"""Writes the shortcut that turns mobile data off and on for the xtool app, unsigned.

Its input is the text "off" or "on"; for anything else ("check") it changes nothing. It always
answers with VERSION, which tells the app that the right shortcut ran.
"""
import plistlib
import sys

VERSION = "xtool-mobile-data-1"
INPUT = "6B1F5C0E-6A0B-4C1B-9A60-3F6C2C1F1A01"
ANSWER = "6B1F5C0E-6A0B-4C1B-9A60-3F6C2C1F1A02"

actions = []


def add(name, **parameters):
    actions.append({
        "WFWorkflowActionIdentifier": f"is.workflow.actions.{name}",
        "WFWorkflowActionParameters": parameters,
    })


def output(uuid):
    return {"Type": "ActionOutput", "OutputName": "Text", "OutputUUID": uuid}


def set_data_if_input_is(command, on, group):
    add("conditional", GroupingIdentifier=group, WFControlFlowMode=0, WFCondition=4,
        WFConditionalActionString=command,
        WFInput={"Type": "Variable", "Variable": {
            "Value": output(INPUT), "WFSerializationType": "WFTextTokenAttachment"}})
    add("cellulardata.set", OnValue=on)
    add("conditional", GroupingIdentifier=group, WFControlFlowMode=2)


add("comment", WFCommentActionText="The xtool app runs this to install apps on this iPhone without Wi-Fi.")
# "If ... is" only compares text, which the shortcut's input isn't until it's converted.
add("detect.text", UUID=INPUT,
    WFInput={"Value": {"Type": "ExtensionInput"}, "WFSerializationType": "WFTextTokenAttachment"})
set_data_if_input_is("off", False, "6B1F5C0E-6A0B-4C1B-9A60-3F6C2C1F1A03")
set_data_if_input_is("on", True, "6B1F5C0E-6A0B-4C1B-9A60-3F6C2C1F1A04")
add("gettext", UUID=ANSWER, WFTextActionText=VERSION)
add("output", WFNoOutputSurfaceBehavior="Do Nothing", WFOutput={
    "Value": {"string": "\ufffc", "attachmentsByRange": {"{0, 1}": output(ANSWER)}},
    "WFSerializationType": "WFTextTokenString",
})

shortcut = {
    "WFWorkflowActions": actions,
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowClientVersion": "2700",
    "WFWorkflowHasOutputFallback": False,
    "WFWorkflowHasShortcutInputVariables": True,
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": 59511},
    "WFWorkflowImportQuestions": [],
    "WFWorkflowInputContentItemClasses": ["WFStringContentItem"],
    "WFWorkflowOutputContentItemClasses": ["WFStringContentItem"],
    "WFWorkflowTypes": [],
    "WFQuickActionSurfaces": [],
}
with open(sys.argv[1], "wb") as file:
    plistlib.dump(shortcut, file, fmt=plistlib.FMT_BINARY)
