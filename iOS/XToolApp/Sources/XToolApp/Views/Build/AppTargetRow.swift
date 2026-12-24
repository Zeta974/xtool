import SwiftUI

/// One of a project's apps, with what tells it apart from the others.
struct AppTargetRow: View {
    var target: AppTarget.Summary

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 44, height: 44)
                .clipShape(.rect(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: target.name)
                Group {
                    if let bundleID = target.bundleID { Text(verbatim: bundleID).truncationMode(.middle) }
                    if !details.isEmpty { Text(verbatim: details) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    private var details: String {
        [target.devices, target.version.map { String(localized: "Version \($0)") }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var icon: some View {
        if let picture = Self.picture(target.icon) {
            Image(uiImage: picture).resizable().scaledToFit()
        } else {
            Image(octicon: .deviceMobile, size: 22)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary)
        }
    }

    private static let pictures = NSCache<NSString, UIImage>()

    /// A small copy of an icon. Icons are few, and read once each.
    static func picture(_ file: URL?) -> UIImage? {
        guard let file else { return nil }
        let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let key = "\(file.path) \(date?.timeIntervalSince1970 ?? 0)" as NSString
        if let picture = pictures.object(forKey: key) { return picture }
        guard let picture = UIImage(contentsOfFile: file.path)?.preparingThumbnail(of: CGSize(width: 132, height: 132)),
              let image = picture.cgImage else { return nil }
        let small = UIImage(cgImage: image, scale: 3, orientation: .up)
        pictures.setObject(small, forKey: key)
        return small
    }
}
