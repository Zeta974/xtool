import Foundation
import Testing
@testable import PackLib

private let launchScreenReference = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/LaunchScreenProbe-Xcode")

private let referenceNibs = [
    "LaunchScreen.storyboardc/UIViewController-01J-lp-oVM.nib",
    "LaunchScreen.storyboardc/01J-lp-oVM-view-Ze5-6b-2t3.nib",
    "Splash.storyboardc/UIViewController-Spl-sh-VC1.nib",
    "Splash.storyboardc/Spl-sh-VC1-view-Spl-sh-Vw1.nib",
]

@Test(arguments: referenceNibs)
func nibArchiveRoundTripsXcodesNibs(path: String) throws {
    let original = try Data(contentsOf: launchScreenReference.appendingPathComponent(path))
    let archive = try NibArchive(reading: original)
    #expect(archive.encode() == original)
}

@Test func nibKeySetOrderMatchesNSMutableSet() {
    // NSMutableSet's order for these keys on macOS 26 (from .github/ibtool-probe).
    let keys = [
        "UINibTopLevelObjectsKey", "NSInlinedValue", "UINibEncoderEmptyKey", "UIProxiedObjectIdentifier",
        "NS.bytes", "UIExternalObjectsTableForViewLoading", "UINibName", "UIClassName", "UIOriginalClassName",
        "UINibObjectsKey", "UINibConnectionsKey", "UILabel", "UISource", "UIDestination",
        "UINibVisibleWindowsKey", "UINibAccessibilityConfigurationsKey", "UINibTraitStorageListsKey",
        "UINibKeyValuePairsKey", "IBUINibLNEVersionKey",
    ]
    #expect(NibKeySetOrder.order(keys) == [
        "UISource", "UIClassName", "UILabel", "UIDestination", "UINibTopLevelObjectsKey", "UINibVisibleWindowsKey",
        "NSInlinedValue", "UIExternalObjectsTableForViewLoading", "UIOriginalClassName", "UINibEncoderEmptyKey",
        "UINibAccessibilityConfigurationsKey", "UINibKeyValuePairsKey", "UINibConnectionsKey", "NS.bytes",
        "IBUINibLNEVersionKey", "UINibTraitStorageListsKey", "UINibObjectsKey", "UIProxiedObjectIdentifier",
        "UINibName",
    ])
}
