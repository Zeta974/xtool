import Foundation
import Testing
@testable import XKit

@Test func continuedTasksGetTheNewBundleID() {
    let key = "BGTaskSchedulerPermittedIdentifiers"
    let info: NSMutableDictionary = [key: ["com.example.App.export.*", "com.example.App.refresh", "com.example.Apple.*"]]
    AutoSigner.renameBackgroundTasks(in: info, from: "com.example.App", to: "XTL-1.com.example.App")
    #expect(info[key] as? [String] == [
        "com.example.App.export.*", "com.example.App.refresh", "com.example.Apple.*",
        "XTL-1.com.example.App.export.*",
    ])
}
