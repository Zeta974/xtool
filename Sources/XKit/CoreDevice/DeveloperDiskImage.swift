import Foundation

/// The personalized disk image that Xcode mounts on devices with iOS 17 and later, for launching and
/// debugging apps. A device takes it only with a ticket that Apple's server signs for its contents.
public enum DeveloperDiskImage {
    /// A copy of the `iOS_DDI` image that comes with Xcode
    public static let source = URL(
        string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Personalized"
    )!

    public static let files = ["BuildManifest.plist", "Image.dmg.trustcache", "Image.dmg"]
}
