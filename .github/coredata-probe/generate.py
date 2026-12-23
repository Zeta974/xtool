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

# Extras that the first run left open.
model("RelationTransientMany", e("A", r("bs", "B", "a", True, transient="YES"), r("c", "B", "d", transient="YES"), a("x"), a("t", transient="YES")),
      e("B", r("a", "A", "bs", transient="YES"), r("d", "A", "c")))
model("RelationTransientOrdered", e("A", r("bs", "B", "a", True, transient="YES", ordered="YES"), r("cs", "B", None, True), a("x")),
      e("B", r("a", "A", "bs")))
model("AttrPreserve", e("A", a("x", preserveAfterDeletion="YES"), a("y")))
model("ConfigMany", *[e(n, a("x")) for n in ("Dog", "Cat", "Bird", "Fish", "Ant")],
      *[config(n, *m) for n, m in (("Local", ["Fish", "Dog", "Ant"]), ("Cloud", ["Ant", "Bird", "Cat", "Dog", "Fish"]), ("Shared", ["Cat"]),
                                   ("Private", ["Bird", "Ant"]), ("Archive", []), ("zeta", ["Dog", "Bird"]), ("Beta", ["Fish", "Cat"]))])
model("RequestMany", *[e(n, a("x")) for n in ("Dog", "Cat")],
      *[fr(n, k, predicateString="x == &quot;a&quot;" if i % 2 else None) for i, (n, k) in enumerate(
          (("byName", "Dog"), ("All", "Cat"), ("recent", "Dog"), ("Today", "Cat"), ("b", "Dog"), ("a", "Cat"), ("Later", "Dog"), ("Old", "Cat")))])
model("RequestAll", e("A", a("x")), fr("Q", fetchLimit="5", fetchBatchSize="20", resultType="2", includesSubentities="NO", includesPropertyValues="NO",
                                       returnObjectsAsFaults="NO", returnDistinctResults="YES", predicateString="x == nil"))
model("RequestPropertiesToFetch", e("A", a("x"), a("y")), fr("Q", resultType="2", returnDistinctResults="YES", propertiesToFetch="x"))
model("FetchedTransient", e("A", a("x"), a("t", transient="YES"), r("b", "A", "c"), r("c", "A", "b", True),
      tag("fetchedProperty", "f", '<fetchRequest name="fetchedPropertyFetchRequest" entity="A" predicateString="x == nil"/>', optional="YES")))
model("LongRelation", e("A", r("aVeryLongRelationshipNameThatGoesOnAndOnAndOnUntilItIsReallyQuiteLong", "A", None)))
model("CamelRelation", e("A", r("ownerUser", "A", None), r("z", "A", None), r("Upper1", "A", None, ordered="YES", many=True)))
model("SiblingNames", e("P"), e("Q", a("x"), r("o", "P", None), parentEntity="P"), e("R", a("x"), r("o", "C", None), parentEntity="P"), e("C", a("o")))
model("SiblingInverse", e("P"), e("Q", r("m", "C", "one", True), parentEntity="P"), e("R", r("m", "C", "two", True, ordered="YES"), parentEntity="P"),
      e("C", r("one", "Q", "m"), r("two", "R", "m")))
model("ManyManySelf", e("A", r("up", "A", "down", True), r("down", "A", "up", True)))
model("ManyManyOrderedOne", e("A", r("bs", "B", "as", True, ordered="YES")), e("B", r("as", "A", "bs", True)))
model("NoInverseMany", e("A", r("b", "B", None, True), r("c", "B", None, True, ordered="YES"), r("d", "B", None)), e("B", a("x")), e("C", r("b", "B", None, True)))
model("OneToSub", e("A", r("p", "P", None)), e("P", a("x")), e("Q", a("y"), r("as", "A", None, True), parentEntity="P"))
model("InfoOrder", e("A", a("x", body=info(zeta="1", alpha="2", mid="3", b="4")), info(k="v", b="c", zz="d", aa="e")))
model("InfoShared", e("A", a("x", body=info(k="v")), a("y", body=info(k="v")), info(k="v")), e("B", a("x"), info(k="v")))
model("ModifierRenameAll", e("A", a("x", versionHashModifier="m1", elementID="o1"), a("w", elementID="A"), r("b", "B", "a", versionHashModifier="m2", elementID="o2"),
      versionHashModifier="m3", elementID="o3"), e("B", r("a", "A", "b", elementID="x"), a("s", defaultValueString="o1"), elementID="A"))

# Random models: many names, kinds and shapes at once, to check the rules found from the small ones.
rng = random.Random(1126)
NAMES = ("name title body text date created updated createdAt updatedAt count kind size color isDone rank index identifier uuid url link image "
         "imageData thumb notes note tags item items parent children owner user users email phone address city zip latitude price amount total "
         "active hidden sortOrder startDate endDate firstName lastName status summary detail category x y z a b").split()
ENTITIES = "Dog Cat Bird Fish Note Folder Tag User Account Item Event Photo Album Zed Ant".split()
for number in range(140):
    count = rng.choice([1, 1, 2, 2, 3, 3, 4, 6])
    names = rng.sample(ENTITIES, count)
    parent = {}
    for i, n in enumerate(names[1:], 1):
        if rng.random() < .3:
            parent[n] = names[rng.randrange(i)]

    def ancestors(n):
        while n in parent:
            n = parent[n]
            yield n

    used = {n: set() for n in names}

    def pick(n):
        # Core Data refuses a property that an ancestor or a descendant already has.
        family = [m for m in names if m == n or n in ancestors(m) or m in ancestors(n)]
        name = rng.choice([x for x in NAMES if not any(x in used[m] for m in family)])
        used[n].add(name)
        return name

    parts = {n: [] for n in names}
    for n in names:
        for _ in range(rng.choice([0, 1, 2, 3, 4, 5, 8, 12]) if number % 2 else rng.choice([1, 2, 3])):
            t = rng.choice(TYPES)
            parts[n].append(a(pick(n), t, optional=rng.choice(["YES", None]), transient="YES" if rng.random() < .08 else None,
                              usesScalarValueType="YES" if t in NUMBERS and rng.random() < .5 else None,
                              defaultValueString="7" if t in NUMBERS and rng.random() < .3 else None))
    for _ in range(rng.choice([0, 1, 2, 3, 5]) if number % 3 else 0):
        x, y = rng.choice(names), rng.choice(names)
        p, q = pick(x), pick(y)
        many, many2 = rng.random() < .5, rng.random() < .4
        order = lambda m: "YES" if m and rng.random() < .3 else None
        parts[x].append(r(p, y, q, many, ordered=order(many), rule=rng.choice(["Nullify", "Cascade", "Deny"])))
        parts[y].append(r(q, x, p, many2, ordered=order(many2)))
    for n in names:
        rng.shuffle(parts[n])
    model(f"Random{number}", *[e(n, *parts[n], parentEntity=parent.get(n), isAbstract="YES" if rng.random() < .1 else None) for n in names])

# Long names: the archiver only shares equal strings when they are the same object, which short
# (tagged) strings always are.
LONG = "lastModificationTimestamp"
model("LongAttribute", e("DocumentCollectionEntry", a(LONG, "Date"), a("aSecondVeryLongAttributeName", elementID="anOldAndVeryLongAttributeName")))
model("LongRelations", e("DocumentCollectionEntry", r("belongsToTheCollection", "DocumentCollectionFolder", "containsTheseEntries")),
      e("DocumentCollectionFolder", r("containsTheseEntries", "DocumentCollectionEntry", "belongsToTheCollection", True)))
model("LongInherited", e("DocumentCollectionEntry", a(LONG, "Date")), e("SpecialDocumentCollectionEntry", a("aSecondVeryLongAttributeName"),
      parentEntity="DocumentCollectionEntry"))
model("LongIndexes", e("DocumentCollectionEntry", a(LONG, "Integer 16"), a("identifierOfTheDocument"),
      index("byLastModificationTimestamp", (LONG, "Binary", "ascending", None), ("identifierOfTheDocument", "Binary", "descending", None),
            partialIndexPredicate=LONG + " != nil"),
      index("byLowercaseIdentifier", ("lowercase:(identifierOfTheDocument)", "Binary", "ascending", "String")),
      unique(["identifierOfTheDocument"], [LONG, "identifierOfTheDocument"])))
model("LongRequests", e("DocumentCollectionEntry", a(LONG, "Integer 16"), a("identifierOfTheDocument"),
      tag("fetchedProperty", "newerDocumentsInTheCollection", '<fetchRequest name="fetchedPropertyFetchRequest" entity="DocumentCollectionEntry" '
          f'predicateString="{LONG} &gt; $FETCH_SOURCE.{LONG}"/>', optional="YES")),
      fr("RecentlyModifiedDocuments", "DocumentCollectionEntry", predicateString=LONG + " == 12"),
      fr("DocumentsWithTheIdentifier", "DocumentCollectionEntry", predicateString="identifierOfTheDocument == $identifierOfTheDocument"),
      config("LocalConfigurationName", "DocumentCollectionEntry"), config("CloudConfigurationName", "DocumentCollectionEntry"))
model("LongInfo", e("DocumentCollectionEntry", a(LONG, defaultValueString="identifierOfTheDocument", body=info(identifierOfTheDocument="identifierOfTheDocument")),
      a("identifierOfTheDocument", defaultValueString="identifierOfTheDocument", versionHashModifier="aVeryLongModifierString"),
      a("transformedPropertyValue", "Transformable", valueTransformerName="NSSecureUnarchiveFromData", customClassName="DocumentCollectionEntry"),
      a("anotherTransformedValue", "Transformable", valueTransformerName="NSSecureUnarchiveFromData", customClassName="DocumentCollectionEntry"),
      info(identifierOfTheDocument="aVeryLongModifierString"), versionHashModifier="aVeryLongModifierString"))
model("LongDerived", e("DocumentCollectionEntry", a("identifierOfTheDocument"), tag("attribute", "lowercaseIdentifierOfTheDocument", optional="YES",
      attributeType="String", derived="YES", derivationExpression="lowercase:(identifierOfTheDocument)")))
model("StringLimits", e("A", a("aVeryLongStringAttribute", minValueString="3", maxValueString="30", regularExpressionString="[a-z]+[0-9]+[A-Z]*", body=info(k="v"),
                                elementID="old", versionHashModifier="m", defaultValueString="abc"),
                        a("anotherLongStringAttribute", maxValueString="30", regularExpressionString="[a-z]+[0-9]+[A-Z]*")))
model("AttributeEverything", e("A", a("d", "Date", minDateTimeInterval="600000000", maxDateTimeInterval="800000000", defaultDateTimeInterval="700000000",
                                      body=info(k="v"), elementID="old", versionHashModifier="m", spotlightIndexingEnabled="YES", allowsCloudEncryption="YES"),
                               a("n", "Decimal", minValueString="1.5", maxValueString="99.25", defaultValueString="2.75"),
                               a("i", "Integer 32", minValueString="1", maxValueString="1", defaultValueString="1"),
                               a("f", "Float", minValueString="0.1", maxValueString="2.5", defaultValueString="0.1"),
                               a("g", "Double", minValueString="0.1", maxValueString="1e10", defaultValueString="-0")))
model("IndexEverything", e("A", a("x"), a("y", "Double"), a("z", "Double"), info(k="v"),
                           index("byX", ("x", "Binary", "ascending", None), partialIndexPredicate="y &gt; 1"),
                           index("byLow", ("lowercase:(x)", "Binary", "ascending", "String"), ("y", "Binary", "descending", None)),
                           index("byUp", ("uppercase:(x)", "Binary", "descending", "String"), ("lowercase:(x)", "Binary", "descending", "String"),
                                 partialIndexPredicate="x != nil"), unique(["x"], ["y", "z"], ["z"]), versionHashModifier="m"),
      e("B", a("s", "Float"), a("t", "Float"), index("geo", ("s", "RTree", "ascending", None), ("t", "RTree", "ascending", None)), parentEntity="A"))
model("DerivedFunctions", e("A", a("s"), a("n", "Double"), r("bs", "B", "a", True),
      *[tag("attribute", f"d{i}", optional="YES", attributeType=t, derived="YES", derivationExpression=x) for i, (t, x) in enumerate((
          ("String", "uppercase:(s)"), ("String", "canonical:(s)"), ("Double", "bs.@sum.v"), ("Double", "bs.@max.v"), ("Integer 64", "bs.@count"), ("String", "s"),
          ("Double", "bs.@avg.v"), ("Double", "bs.@min.v")))]), e("B", a("v", "Double"), r("a", "A", "bs")))

# Predicates and expressions, one model each so that one momc refuses doesn't hide the others.
for i, text in enumerate((
        'x == 1 AND s == "a"', 'x == 1 && s == "a"', 'x == 1 AND s == "a" AND b == YES', 'x == 1 OR s == "a"', 'x == 1 OR s == "a" OR x == 2', 'NOT x == 1',
        'x == 1 AND (s == "a" OR s == "b")', '(x == 1 AND s == "a") OR s == "b"', 'x == 1 OR s == "a" AND b == YES', '!(x == 1)', 'NOT (x == 1 AND x == 2)',
        's CONTAINS "a"', 's CONTAINS[cd] "a"', 's CONTAINS[c] $TEXT', 's BEGINSWITH "a"', 's BEGINSWITH[cd] "a"', 's ENDSWITH "a"', 's ENDSWITH[c] "a"',
        's LIKE "a*"', 's LIKE[c] "a*"', 's MATCHES "a+"', 's MATCHES[c] "a+"', 's ==[c] "a"', 's ==[cd] "a"', 's !=[c] "a"',
        'x IN {1, 2, 3}', 's IN {"a", "b"}', 'x IN $LIST', 'x BETWEEN {1, 10}', 'NOT x IN {1, 2}', 'x == nil', 'x != nil', 'x == NULL', 'x == NIL',
        'ANY cs.x == 1', 'ALL cs.x > 1', 'SOME cs.x == 1', 'NONE cs.x == 1', 'cs.@count > 0', 'cs.@count == 0', 'c.x == 1', 'c.c.x == 1', 'c == nil', 'c == $C',
        'x > 1', 'x >= 1', 'x < 1', 'x <= 1', 'x != 1', 'x <> 1', 'x = 1', 'x => 1', 'x =< 1', '1 < x', 'x == 1.5', 'x == -1', 'x == -1.5', 'x == 10000000000', 'x == 0x10',
        'b == YES', 'b == NO', 'b == TRUE', 'b == false', 'b == 1', "s == 'a'", 's == "it\\"s"', 's == ""', 'x == x', 'x + 1 == 2', 'x * 2 > 3 - 1', 'x / 2 == 1', 'x ** 2 == 4',
        '-x == 1', '(x) == 1', 'SUBQUERY(cs, $c, $c.x == 1).@count > 0', 'TRUEPREDICATE', 'FALSEPREDICATE', 'self == $X', 'SELF.x == 1', 'x == $FETCH_SOURCE.x',
        's == $FETCHED_PROPERTY.name', 'd > now()', 'd > CAST(1, "NSDate")', 'lowercase:(s) == "a"', 'sum:({1, 2}) == 3', 'length:(s) == 3', '$x == 1', 'x == $y AND s CONTAINS $z',
        's==\"a\"', 'x==1', ' x == 1 ', 'x == 1 and s == "a"', 'not x == 1', '#x == 1', 's == "é"', 's.length > 3', 'cs.@max.x == 1', 'cs.x CONTAINS 1', 'ANY cs.x IN {1, 2}',
        'x == 1 AND x == 2 OR x == 3 AND x == 4', 'x==1&&b==NO||s=="a"')):
    text = text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('\\"', "\\&quot;").replace('"', "&quot;")
    model(f"Predicate{i}", e("A", a("x", "Integer 32"), a("s"), a("b", "Boolean"), a("d", "Date"), r("c", "A", "cs"), r("cs", "A", "c", True)),
          fr("Q", predicateString=text))

# Fetch request options, spelled as momc's own code spells them (see momc-strings.txt).
for n, kw in {
    "Subentities": {"includeSubentities": "NO"}, "Values": {"includePropertyValues": "NO"}, "Faults": {"returnObjectsAsFaults": "NO"},
    "Faults2": {"returnsObjectsAsFaults": "NO"}, "Pending": {"includePendingChanges": "NO"}, "Pending2": {"includesPendingChanges": "NO"},
    "Distinct": {"returnDistinctResults": "YES"}, "Distinct2": {"returnsDistinctResults": "YES"}, "Values2": {"includesPropertyValues": "NO"},
    "Offset": {"fetchOffset": "3"}, "Refresh": {"shouldRefreshRefetchedObjects": "YES"}, "Type4": {"resultType": "4"}, "All": {
        "includeSubentities": "NO", "includePropertyValues": "NO", "returnObjectsAsFaults": "NO", "returnDistinctResults": "YES", "resultType": "2",
        "fetchLimit": "4", "fetchBatchSize": "5"},
}.items():
    model("Option" + n, e("A", a("x")), fr("Q", **kw))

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
