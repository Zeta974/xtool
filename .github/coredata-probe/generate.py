#!/usr/bin/env python3
"""Write the models and key sets for the .omo (optimized model) probe into a folder.

momc only writes an .omo for models with several versions, so every model gets an empty first
version. Usage: generate.py <models folder> <output folder>
"""
import json, pathlib, random, sys

HEAD = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<model type="com.apple.IDECoreDataModeler.DataModel" '
        'documentVersion="1.0" lastSavedToolsVersion="23605" systemVersion="24G84" minimumToolsVersion="Automatic" '
        'sourceLanguage="Swift" userDefinedModelVersionIdentifier="">\n')
CURRENT = ('<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
           '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n'
           '\t<key>_XCCurrentVersionName</key>\n\t<string>Model 2.xcdatamodel</string>\n</dict>\n</plist>\n')

source, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])


def write(name, contents):
    bundle = out / "models" / name / "Model.xcdatamodeld"
    for version, text in (("Model", HEAD + "</model>\n"), ("Model 2", contents)):
        folder = bundle / f"{version}.xcdatamodel"
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "contents").write_text(text)
    (bundle / ".xccurrentversion").write_text(CURRENT)


def model(name, *parts):
    write("G" + name, HEAD + "\n".join(parts) + "\n</model>\n")


def e(name, *parts, **kw):
    a = {"representedClassName": name, "syncable": "YES", **kw}
    a = "".join(f' {k}="{v}"' for k, v in a.items() if v is not None)
    return f'<entity name="{name}"{a}>' + "".join(parts) + "</entity>"


def tag(kind, name, body="", **kw):
    a = "".join(f' {k}="{v}"' for k, v in kw.items() if v is not None)
    return f'<{kind} name="{name}"{a}>{body}</{kind}>'


def a(name, kind="String", body="", optional="YES", **kw):
    return tag("attribute", name, body, optional=optional, attributeType=kind, **kw)


def r(name, dest, inverse, many=False, rule="Nullify", inverseEntity=None, optional="YES", body="", **kw):
    if not many:
        kw.setdefault("maxCount", 1)
    return tag("relationship", name, body, optional=optional, toMany="YES" if many else None, deletionRule=rule,
               destinationEntity=dest, inverseName=inverse, inverseEntity=(inverseEntity or dest) if inverse else None, **kw)


def info(**kw):
    return "<userInfo>" + "".join(f'<entry key="{k}" value="{v}"/>' for k, v in kw.items()) + "</userInfo>"


def index(name, *elements, **kw):
    return tag("fetchIndex", name, "".join(
        '<fetchIndexElement %s type="%s" order="%s"/>' % (
            (f'expression="{p}" expressionType="{x}"' if x else f'property="{p}"'), t, o)
        for p, t, o, x in elements), **kw)


def unique(*groups):
    return "<uniquenessConstraints>" + "".join(
        "<uniquenessConstraint>" + "".join(f'<constraint value="{n}"/>' for n in g) + "</uniquenessConstraint>"
        for g in groups) + "</uniquenessConstraints>"


TYPES = ["Integer 16", "Integer 32", "Integer 64", "Decimal", "Double", "Float", "String", "Boolean", "Date", "Binary",
         "UUID", "URI", "Transformable"]
NUMBERS = TYPES[:6]
# Attribute types, their defaults and their limits.
for t in TYPES:
    s = t.replace(" ", "")
    model("Type" + s, e("A", a("x", t)))
    model("TypeScalar" + s, e("A", a("x", t, usesScalarValueType="YES", optional=None)))
for t in NUMBERS:
    s = t.replace(" ", "")
    model("Default" + s, e("A", a("x", t, defaultValueString="7")))
    model("DefaultNeg" + s, e("A", a("x", t, defaultValueString="-3" if "Int" in t else "-3.25")))
    model("Min" + s, e("A", a("x", t, minValueString="2")))
    model("Max" + s, e("A", a("x", t, maxValueString="9")))
    model("MinMaxDefault" + s, e("A", a("x", t, minValueString="2", maxValueString="9", defaultValueString="4")))
model("DefaultBig", e("A", a("x", "Integer 64", defaultValueString="9000000000", minValueString="-9000000000")))
model("DefaultTrue", e("A", a("x", "Boolean", defaultValueString="YES")))
model("DefaultFalse", e("A", a("x", "Boolean", defaultValueString="NO")))
model("DefaultDate", e("A", a("x", "Date", defaultDateTimeInterval="700000000")))
model("MinMaxDate", e("A", a("x", "Date", minDateTimeInterval="600000000", maxDateTimeInterval="800000000")))
model("DefaultUUID", e("A", a("x", "UUID", defaultValueString="E621E1F8-C36C-495A-93FC-0C247A3E6E5F")))
model("DefaultURI", e("A", a("x", "URI", defaultValueString="https://example.com/a")))
model("DefaultDecimal", e("A", a("x", "Decimal", defaultValueString="123456789.125")))
model("DefaultStrings", e("A", a("x", defaultValueString="b"), a("y", defaultValueString="A"), a("z", defaultValueString="b"),
                          a("w", defaultValueString="Untitled é 😀"), a("v", defaultValueString="")))
model("StringMin", e("A", a("x", minValueString="3")))
model("StringMax", e("A", a("x", maxValueString="30")))
model("StringRegex", e("A", a("x", regularExpressionString="[a-z]+")))
model("StringAll", e("A", a("x", minValueString="3", maxValueString="30", regularExpressionString="[a-z]+", defaultValueString="abc")))
# Flags and extras of attributes.
for n, kw in {
    "Transient": {"transient": "YES"}, "External": {"kind": "Binary", "allowsExternalBinaryDataStorage": "YES"},
    "Spotlight": {"spotlightIndexingEnabled": "YES"}, "History": {"preservesValueInHistoryOnDeletion": "YES"},
    "Encrypted": {"allowsCloudEncryption": "YES"}, "Renamed": {"elementID": "old"}, "Modifier": {"versionHashModifier": "m"},
    "Transformer": {"kind": "Transformable", "valueTransformerName": "NSSecureUnarchiveFromData"},
    "TransformerClass": {"kind": "Transformable", "valueTransformerName": "Mine", "customClassName": "[String]"},
    "CustomClass": {"kind": "Transformable", "customClassName": "NSArray"}, "Indexed": {"indexed": "YES"},
    "Stored": {"storedInTruthFile": "YES"}, "Info": {"body": info(k="v", b="c")},
}.items():
    model("Attr" + n, e("A", a("x", **kw)))
model("Derived", e("A", a("x"), tag("attribute", "low", optional="YES", attributeType="String", derived="YES",
                                    derivationExpression="lowercase:(x)")))
model("DerivedCount", e("A", tag("attribute", "n", optional="YES", attributeType="Integer 64", derived="YES",
                                 derivationExpression="bs.@count", usesScalarValueType="YES"), r("bs", "B", "a", True)),
      e("B", r("a", "A", "bs")))
model("DerivedNow", e("A", tag("attribute", "n", optional="YES", attributeType="Date", derived="YES", derivationExpression="now()")))
model("Composite", e("A", a("c", "Composite", elements="C")),
      tag("compositeAttribute", "C", a("lat", "Double", defaultValueString="0"), representedClassName="C"),
      )
model("Composite2", e("A", a("c", "Composite", elements="C"), a("x")),
      tag("compositeAttribute", "C", a("lat", "Double", defaultValueString="0") + a("lon", "Double") + a("name"), representedClassName="C"))
# Entities.
model("EntityInfo", e("A", a("x"), info(k="v", b="c")))
model("EntityModifier", e("A", a("x"), versionHashModifier="m"))
model("EntityRenamed", e("A", a("x"), elementID="old"))
model("EntityNoClass", e("A", a("x"), representedClassName=None))
model("EntityModuleClass", e("A", a("x"), representedClassName=".A"))
model("EntityAbstract", e("A", a("x"), isAbstract="YES"))
model("EntityNotSyncable", e("A", a("x"), syncable="NO"))
model("EntityClassNames", e("A", a("x"), representedClassName="Zed"), e("B", a("x"), representedClassName="Alpha"),
      e("C", a("x"), representedClassName="NSManagedObject"))
model("Codegen", e("A", a("x"), codeGenerationType="class"), e("B", a("x"), codeGenerationType="category"))
for n in range(3, 9):
    names = ["Dog", "Cat", "Bird", "Fish", "Dot", "Catalog", "Zebra", "Ant"][:n]
    model(f"Entities{n}", *[e(m, *[a(f"p{i}") for i in range(1 + k % 3)]) for k, m in enumerate(names)])
for n in range(3, 14):
    names = ["title", "body", "created", "updated", "count", "color", "note", "name", "kind", "size", "isDone", "rank", "tag"][:n]
    model(f"Attributes{n}", e("Item", *[a(m, TYPES[k % 10]) for k, m in enumerate(names)]))
model("Inherit3", e("P", a("x")), e("Q", a("y"), parentEntity="P"), e("R", a("z"), parentEntity="Q"))
model("InheritSiblings", e("P", a("x"), isAbstract="YES"), e("B", a("y"), parentEntity="P"), e("A", a("z"), parentEntity="P"),
      e("C", a("w"), a("v")))
model("InheritTree", e("M", a("x")), e("Z", a("y"), parentEntity="M"), e("K", a("z"), parentEntity="M"),
      e("Y", a("w"), parentEntity="Z"), e("L", parentEntity="K"), e("B", a("v")))
model("InheritRelation", e("P", a("x"), r("c", "C", "p")), e("Q", a("y"), r("d", "C", "q", True), parentEntity="P"),
      e("C", r("p", "P", "c"), r("q", "Q", "d")))
# Relationships.
for rule in ["Nullify", "Cascade", "Deny", "No Action"]:
    model("Rule" + rule.replace(" ", ""), e("A", r("b", "B", "a", rule=rule)), e("B", r("a", "A", "b", rule=rule)))
model("OneMany", e("A", r("bs", "B", "a", True)), e("B", r("a", "A", "bs")))
model("ManyMany", e("A", r("bs", "B", "as", True)), e("B", r("as", "A", "bs", True)))
model("Ordered", e("A", r("bs", "B", "a", True, ordered="YES")), e("B", r("a", "A", "bs")))
model("OrderedBoth", e("A", r("bs", "B", "as", True, ordered="YES")), e("B", r("as", "A", "bs", True, ordered="YES")))
model("Counts", e("A", r("bs", "B", "a", True, minCount=2, maxCount=5)), e("B", r("a", "A", "bs", optional=None)))
model("RelationRequired", e("A", r("b", "B", "a", optional=None, minCount=1)), e("B", r("a", "A", "b", optional=None)))
model("NoInverse", e("A", r("b", "B", None), r("c", "B", None, True)), e("B"))
model("SelfRelation", e("A", r("parent", "A", "children"), r("children", "A", "parent", True)))
model("SelfInverse", e("A", r("peer", "A", "peer")))
model("RelationExtras", e("A", r("b", "B", "a", versionHashModifier="m", elementID="old", body=info(k="v"), transient="YES")),
      e("B", r("a", "A", "b", spotlightIndexingEnabled="YES")))
model("SeveralRelations", e("A", a("n"), r("b", "B", "a"), r("c", "C", "as"), r("d", "B", "e", True)),
      e("B", r("a", "A", "b"), r("e", "A", "d"), a("m")), e("C", r("as", "A", "c", True), a("o")))
# Indexes and constraints.
model("Index1", e("A", a("x"), index("byX", ("x", "Binary", "ascending", None))))
model("IndexDescending", e("A", a("x"), index("byX", ("x", "Binary", "descending", None))))
model("IndexTwo", e("A", a("x"), a("y"), index("byXY", ("x", "Binary", "ascending", None), ("y", "Binary", "descending", None))))
model("IndexSeveral", e("A", a("x"), a("y"), index("byY", ("y", "Binary", "ascending", None)), index("byX", ("x", "Binary", "ascending", None))))
model("IndexPartial", e("A", a("x"), index("byX", ("x", "Binary", "ascending", None), partialIndexPredicate="x != nil")))
model("IndexRTree", e("A", a("x", "Double"), a("y", "Double"), index("geo", ("x", "RTree", "ascending", None), ("y", "RTree", "ascending", None))))
model("IndexExpression", e("A", a("x"), index("byX", ("lowercase:(x)", "Binary", "ascending", "String"))))
model("IndexRelation", e("A", r("b", "B", "a"), index("byB", ("b", "Binary", "ascending", None))), e("B", r("a", "A", "b")))
model("IndexInherited", e("P", a("x"), index("byX", ("x", "Binary", "ascending", None))), e("Q", a("y"), index("byY", ("y", "Binary", "ascending", None)), parentEntity="P"))
model("Unique1", e("A", a("x"), unique(["x"])))
model("UniqueTwo", e("A", a("x"), a("y"), unique(["y"], ["x"])))
model("UniqueCompound", e("A", a("x"), a("y"), unique(["y", "x"])))
model("UniqueModifier", e("A", a("x"), unique(["x"]), versionHashModifier="m"))
model("UniqueInherited", e("P", a("x"), unique(["x"])), e("Q", a("y"), unique(["y"]), parentEntity="P"))
# Fetched properties, fetch requests, configurations.
model("Fetched", e("A", a("x"), tag("fetchedProperty", "f", '<fetchRequest name="fetchedPropertyFetchRequest" entity="A" predicateString="x == $FETCH_SOURCE.x"/>', optional="YES")))
model("FetchedTwo", e("A", a("x"), tag("fetchedProperty", "g", '<fetchRequest name="fetchedPropertyFetchRequest" entity="B" predicateString="y == 1" fetchLimit="3"/>', optional="YES"),
      tag("fetchedProperty", "f", '<fetchRequest name="fetchedPropertyFetchRequest" entity="A" predicateString="x == $FETCH_SOURCE.x"/>', optional="YES", )), e("B", a("y", "Integer 16")))


def fr(name, entity="A", **kw):
    return tag("fetchRequest", name, entity=entity, **kw)


for n, kw in {
    "Plain": {}, "Predicate": {"predicateString": "x == &quot;a&quot;"}, "Limit": {"fetchLimit": "5"}, "Batch": {"fetchBatchSize": "20"},
    "NoSub": {"includesSubentities": "NO"}, "Dictionary": {"resultType": "2"}, "IDs": {"resultType": "1"},
    "NoValues": {"includesPropertyValues": "NO"}, "NoFaults": {"returnObjectsAsFaults": "NO"},
    "Distinct": {"returnDistinctResults": "YES", "resultType": "2"}, "NoPending": {"includesPendingChanges": "NO"},
}.items():
    model("Request" + n, e("A", a("x")), fr("Q", **kw))
model("RequestSeveral", e("A", a("x")), e("B", a("y")), fr("Zz", predicateString="x == nil"), fr("Aa", "B"), fr("Mm", "B", fetchLimit="3"))


def config(name, *entities):
    return tag("configuration", name, "".join(f'<memberEntity name="{n}"/>' for n in entities))


model("ConfigOne", e("A", a("x")), config("Local", "A"))
model("ConfigTwo", e("A", a("x")), e("B", a("y")), config("Local", "A"), config("Cloud", "B", "A"))
model("ConfigEmpty", e("A", a("x")), config("Local"))
model("ConfigDefault", e("A", a("x")), e("B", a("y")), config("Default", "A"))
model("ConfigCloudKit", e("A", a("x")), tag("configuration", "Cloud", '<memberEntity name="A"/>', usedWithCloudKit="YES"))
model("ModelIdentifier", e("A", a("x")))
write("GModelIdentifier", (HEAD + e("A", a("x")) + "</model>\n").replace('ModelVersionIdentifier=""', 'ModelVersionIdentifier="v9"'))

# The older one-version models.
for folder in sorted(source.iterdir()):
    old = folder / "Model.xcdatamodeld"
    if not (old / ".xccurrentversion").exists():
        write("Two" + folder.name, (old / "Model.xcdatamodel" / "contents").read_text())

# Key sets for Foundation's/Core Data's perfect-hash tables (NSKnownKeysMappingStrategy).
random.seed(26)
WORDS = ("name title body text date created updated createdAt updatedAt count kind type size color isDone done rank order index "
         "identifier id uuid url link image imageURL imageData thumb notes note tags tag items item parent children owner user users "
         "email phone address city state zip country latitude longitude altitude price amount total currency active enabled hidden "
         "sortOrder sortIndex startDate endDate dueDate firstName lastName middleName nickname status summary detail details "
         "subtitle category categories a b c x y z ab ba aa bb abc abd acd bcd").split()
sets = [["a"], ["ab"], ["a", "b"], ["b", "a"], ["a", "c"], ["a", "ab"], ["ab", "ba"], ["ab", "cd"], ["ab", "ac"], ["ac", "ab"], ["ba", "ca"],
        ["aab", "aba", "baa"], ["aab", "aba", "baa", "bbb"], ["abc", "abd", "bbc", "bbd"], ["ab", "cd", "ad", "cb"], ["é", "e"], ["éa", "ea", "ab"],
        ["日本", "日木"], ["a", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"], ["x1", "x2", "x3"], ["x2", "x1", "x9"], ["_pk", "_ent", "_opt"]]
for n in range(1, 41):
    for _ in range(40):
        sets.append(random.sample(WORDS, n))
for alphabet, length in (("ab", 3), ("ab", 6), ("abc", 4), ("abcdefgh", 3), ("abcdefghijklmnopqrstuvwxyz", 5), ("az", 7), ("aZ_9", 4)):
    for n in (2, 3, 4, 5, 6, 8, 12, 20, 40):
        for _ in range(12):
            s = set()
            for _ in range(n * 3):
                s.add("".join(random.choice(alphabet) for _ in range(length if random.random() < .8 else random.randint(1, length))))
            s = sorted(s)
            random.shuffle(s)
            sets.append(s[:n])
for n in (60, 100, 200, 400):
    for _ in range(3):
        sets.append(list({"%s%s" % (random.choice(WORDS), random.choice(["", "At", "ID", "2", "Value"])) for _ in range(n)}))
(out / "keysets.json").write_text(json.dumps(sets, ensure_ascii=False))
