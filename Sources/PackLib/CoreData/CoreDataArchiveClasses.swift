extension CoreDataModelCompiler {
    static let sharedClassNames: Set<String> = [
        "NSObject", "NSMutableDictionary", "NSDictionary", "NSArray", "NSMutableArray", "NSSet", "NSExpression",
        "NSSelfExpression", "NSConstantValueExpression", "NSPredicateOperator", "NSComparisonPredicate", "NSPredicate",
        "NSKeyPathSpecifierExpression", "NSKeyPathExpression", "NSFunctionExpression", "NSEqualityPredicateOperator",
        "NSNumber", "NSValue", "NSPersistentStoreRequest", "NSDate", "NSMatchingPredicateOperator",
        "NSCompoundPredicate", "NSInPredicateOperator",
    ]

    // Key insertion orders that reproduce the key order of every object momc wrote for the
    // reference models (Tests/XToolTests/Fixtures/CoreDataProbe-Xcode).
    static let classes: [String: ArchiveClass] = [
        "NSManagedObjectModel": .init(
            keyInsertionOrder: ["NSEntities", "$class", "NSConfigurations", "NSFetchRequestTemplates", "CDMCompilerToolVersion",
                                "NSVersionIdentifiers", "CDMCompilerXcodeVersion"],
            chain: ["NSManagedObjectModel", "NSObject"]),
        "NSMutableDictionary": .init(keyInsertionOrder: ["$class", "NS.keys", "NS.objects"],
                                     chain: ["NSMutableDictionary", "NSDictionary", "NSObject"]),
        "NSDictionary": .init(keyInsertionOrder: ["NS.keys", "$class", "NS.objects"], chain: ["NSDictionary", "NSObject"]),
        "NSEntityDescription": .init(
            keyInsertionOrder: ["NSSuperentity", "NSSubentities", "NSIsAbstract", "NSEntityName", "NSRenamingIdentifier",
                                "NSProperties", "NSUserInfo", "$class", "NSUniqueTuples", "NSVersionHashModifier",
                                "NSFetchIndexDescriptions", "NSClassNameForEntity", "NSManagedObjectModel", "NSCompoundIndexes"],
            chain: ["NSEntityDescription", "NSObject"]),
        "NSAttributeDescription": .init(
            keyInsertionOrder: [
                "_P", "NSIsOptional", "NSValidationPredicates", "NSIsTransient", "NSRenamingIdentifier", "NSEntity",
                "NSAttributeType", "NSUserInfo", "NSAttributeValueClassName", "NSDefaultValue", "NSValidationWarnings",
                "NSPropertyName", "NSValueTransformerName", "$class", "NSFlagsKey", "NSIndexedBySpotlight", "NSIsIndexed",
                "NSAllowsCloudEncryption", "NSIsStoredInTruth", "NSVersionHashModifier",
            ],
            chain: ["NSAttributeDescription", "NSPropertyDescription", "NSObject"]
        ),
        "NSRelationshipDescription": .init(
            keyInsertionOrder: [
                "NSIsOptional", "NSIsOrdered", "NSIsTransient", "NSUserInfo", "NSRenamingIdentifier", "NSInverseRelationship",
                "_P", "NSDeleteRule", "NSDestinationEntity", "NSMaxCount", "NSIndexedBySpotlight", "NSMinCount",
                "NSPropertyName", "_NSDestinationEntityName", "NSVersionHashModifier", "_NSInverseRelationshipName", "$class",
                "NSEntity",
            ],
            chain: ["NSRelationshipDescription", "NSPropertyDescription", "NSObject"]
        ),
        "NSFetchedPropertyDescription": .init(
            keyInsertionOrder: ["NSPropertyName", "NSIsOptional", "$class", "_P", "_NSFetchRequestEntityName", "NSIsTransient",
                                "NSRenamingIdentifier", "NSIsReadOnly", "NSFetchRequest", "NSEntity"],
            chain: ["NSFetchedPropertyDescription", "NSPropertyDescription", "NSObject"]),
        "NSFetchRequest": .init(
            keyInsertionOrder: ["NSEntity", "NSAllocationType", "NSFetchLimit", "NSValuesToFetch",
                "NSRelationshipKeyPathsForPrefetching",
                                "NSPredicate", "NSFetchOffset", "NSHavingPredicate", "NSValuesToGroupBy", "NSSortDescriptors",
                                "NSBatchSize", "$class", "NSResultType", "NSHasFetchRequestFlags", "NSFetchRequestFlags"],
            chain: ["NSFetchRequest", "NSPersistentStoreRequest", "NSObject"]),
        "NSFetchIndexDescription": .init(
            keyInsertionOrder: ["$class", "NSIndexName", "NSIndexElements", "NSEntity", "NSPartialIndexPredicate"],
            chain: ["NSFetchIndexDescription", "NSObject"]),
        "NSFetchIndexElementDescription": .init(
            keyInsertionOrder: [
                "NSFetchIndexElementType", "NSPropertyName", "NSFetchIndexDescription", "NSIndexedProperty", "NSAscending",
                "$class",
            ],
            chain: ["NSFetchIndexElementDescription", "NSObject"]
        ),
        "NSArray": .init(keyInsertionOrder: ["NS.objects", "$class"], chain: ["NSArray", "NSObject"]),
        "NSMutableArray": .init(keyInsertionOrder: ["$class", "NS.objects"], chain: ["NSMutableArray", "NSArray", "NSObject"]),
        "NSSet": .init(keyInsertionOrder: ["$class", "NS.objects"], chain: ["NSSet", "NSObject"]),
        "NSComparisonPredicate": .init(
            keyInsertionOrder: ["NSLeftExpression", "NSRightExpression", "NSPredicateOperator", "$class"],
            chain: ["NSComparisonPredicate", "NSPredicate", "NSObject"]),
        "NSComparisonPredicateOperator": .init(
            keyInsertionOrder: ["NSOperatorType", "NSOptions", "NSVariant", "$class", "NSModifier"],
            chain: ["NSComparisonPredicateOperator", "NSPredicateOperator", "NSObject"]),
        "NSEqualityPredicateOperator": .init(
            keyInsertionOrder: ["NSOperatorType", "NSOptions", "NSNegate", "$class", "NSModifier"],
            chain: ["NSEqualityPredicateOperator", "NSPredicateOperator", "NSObject"]),
        "NSSelfExpression": .init(keyInsertionOrder: ["$class", "NSExpressionType"],
                                  chain: ["NSSelfExpression", "NSExpression", "NSObject"]),
        "NSConstantValueExpression": .init(
            keyInsertionOrder: [
                "NSConstantValueClassName", "NSConstantValue", "NSExpressionType", "$class",
            ],
            chain: ["NSConstantValueExpression", "NSExpression", "NSObject"]
        ),
        "NSKeyPathExpression": .init(
            keyInsertionOrder: ["NSSelectorName", "NSExpressionType", "NSOperand", "$class", "NSArguments"],
            chain: ["NSKeyPathExpression", "NSFunctionExpression", "NSExpression", "NSObject"]),
        "NSKeyPathSpecifierExpression": .init(keyInsertionOrder: ["NSKeyPath", "NSExpressionType", "$class"],
                                              chain: ["NSKeyPathSpecifierExpression", "NSExpression", "NSObject"]),
        "NSVariableExpression": .init(keyInsertionOrder: ["$class", "NSExpressionType", "NSVariable"],
                                      chain: ["NSVariableExpression", "NSExpression", "NSObject"]),
        "NSDecimalNumberPlaceholder": .init(
            keyInsertionOrder: ["NS.mantissa", "NS.compact", "NS.negative", "$class", "NS.mantissa.bo", "NS.length", "NS.exponent"],
            chain: ["NSDecimalNumberPlaceholder", "NSDecimalNumber", "NSNumber", "NSValue", "NSObject"]),
        "NSCompositeAttributeDescription": .init(
            keyInsertionOrder: [
                "$class", "NSAttributeType", "NSAttributeValueClassName", "NSCompositeElements", "NSDefaultValue", "NSEntity",
                "NSFlagsKey", "NSIsOptional", "NSPropertyName", "NSRenamingIdentifier", "NSValueTransformerName", "_P",
            ],
            chain: ["NSCompositeAttributeDescription", "NSAttributeDescription", "NSPropertyDescription", "NSObject"]
        ),
        "NSDerivedAttributeDescription": .init(
            keyInsertionOrder: [
                "NSAttributeValueClassName", "NSIsOptional", "NSIsReadOnly", "NSEntity", "NSPropertyName", "NSFlagsKey", "_P",
                "NSAttributeType", "NSDefaultValue", "$class", "NSRenamingIdentifier", "NSValueTransformerName",
                "NSDerivationExpression", "NSFilteringPredicate",
            ],
            chain: ["NSDerivedAttributeDescription", "NSAttributeDescription", "NSPropertyDescription", "NSObject"]
        ),
        "NSDate": .init(
            keyInsertionOrder: [
                "$class", "NS.time",
            ],
            chain: ["NSDate", "NSObject"]
        ),
        "NSExpressionDescription": .init(
            keyInsertionOrder: [
                "_P", "NSIsReadOnly", "$class", "NSExpressionType", "NSIsOptional", "NSExpression", "NSEntity",
                "NSPropertyName", "NSRenamingIdentifier",
            ],
            chain: ["NSExpressionDescription", "NSPropertyDescription", "NSObject"]
        ),
        "NSFunctionExpression": .init(
            keyInsertionOrder: [
                "$class", "NSArguments", "NSExpressionType", "NSOperand", "NSSelectorName",
            ],
            chain: ["NSFunctionExpression", "NSExpression", "NSObject"]
        ),
        "NSMatchingPredicateOperator": .init(
            keyInsertionOrder: [
                "NSModifier", "NSFlags", "NSOperatorType", "$class",
            ],
            chain: ["NSMatchingPredicateOperator", "NSStringPredicateOperator", "NSPredicateOperator", "NSObject"]
        ),
        "NSLikePredicateOperator": .init(
            keyInsertionOrder: ["$class", "NSModifier", "NSOperatorType", "NSFlags"],
            chain: [
                "NSLikePredicateOperator", "NSMatchingPredicateOperator", "NSStringPredicateOperator",
                "NSPredicateOperator", "NSObject",
            ]
        ),
        "NSSubstringPredicateOperator": .init(
            keyInsertionOrder: ["$class", "NSModifier", "NSOperatorType", "NSFlags", "NSPosition"],
            chain: ["NSSubstringPredicateOperator", "NSStringPredicateOperator", "NSPredicateOperator", "NSObject"]
        ),
        "NSInPredicateOperator": .init(
            keyInsertionOrder: ["$class", "NSModifier", "NSOperatorType", "NSFlags"],
            chain: ["NSInPredicateOperator", "NSPredicateOperator", "NSObject"]
        ),
        "NSBetweenPredicateOperator": .init(
            keyInsertionOrder: ["NSModifier", "NSOperatorType", "$class"],
            chain: ["NSBetweenPredicateOperator", "NSPredicateOperator", "NSObject"]
        ),
        "NSCompoundPredicate": .init(
            keyInsertionOrder: ["NSCompoundPredicateType", "NSSubpredicates", "$class"],
            chain: ["NSCompoundPredicate", "NSPredicate", "NSObject"]
        ),
        "NSTruePredicate": .init(
            keyInsertionOrder: ["$class"], chain: ["NSTruePredicate", "NSPredicate", "NSObject"]
        ),
        "NSFalsePredicate": .init(
            keyInsertionOrder: ["$class"], chain: ["NSFalsePredicate", "NSPredicate", "NSObject"]
        ),
        "NSAggregateExpression": .init(
            keyInsertionOrder: ["NSCollection", "NSExpressionType", "$class"],
            chain: ["NSAggregateExpression", "NSExpression", "NSObject"]
        ),
        "NSSubqueryExpression": .init(
            keyInsertionOrder: ["$class", "NSExpression", "NSSubpredicate", "NSExpressionType", "NSVariable"],
            chain: ["NSSubqueryExpression", "NSExpression", "NSObject"]
        ),
    ]
}
