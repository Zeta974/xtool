import CoreData

// Note uses "Manual/None" codegen: Xcode generates nothing for it.
@objc(Note)
public class Note: NSManagedObject {
    @NSManaged public var text: String?
    @NSManaged public var item: Item?
}
