import Dependencies
import Foundation
#if canImport(AppParity)
import AppParity
#endif

/// How a build differs from Xcode's build of the same project.
struct ParityReport: Hashable, Sendable {
    struct Difference: Hashable, Sendable, Identifiable {
        var id: String
        var subject: String
        var detail: String
    }

    struct Group: Hashable, Sendable, Identifiable {
        var name: String
        var differences: [Difference]
        var id: String { name }
    }

    var appName: String
    var matchingFiles: Int
    var totalFiles: Int
    /// Every kind of check, also the ones that found nothing.
    var groups: [Group]
    var notes: [String]
    /// The whole report, to share.
    var text: String

    var isIdentical: Bool { groups.allSatisfy(\.differences.isEmpty) }
    var differenceCount: Int { groups.reduce(0) { $0 + $1.differences.count } }
}

struct ParityClient: Sendable {
    var compare: @Sendable (_ reference: URL, _ candidate: URL) async throws -> ParityReport
}

extension ParityClient: DependencyKey {
    static let liveValue = ParityClient { reference, candidate in
        #if canImport(AppParity)
        let result = try AppComparison(reference: reference, candidate: candidate)
        return ParityReport(
            appName: result.appName,
            matchingFiles: result.matchingFiles,
            totalFiles: result.totalFiles,
            groups: AppComparison.Area.allCases.map { area in
                ParityReport.Group(
                    name: area.rawValue,
                    differences: result.differences.filter { $0.area == area }.map { difference in
                        ParityReport.Difference(
                            id: difference.id,
                            subject: difference.subject,
                            detail: [difference.bundle, difference.detail].compactMap { $0 }.joined(separator: " · ")
                        )
                    }
                )
            },
            notes: result.notes,
            text: result.text
        )
        #else
        throw SigningUnavailable()
        #endif
    }
}

extension DependencyValues {
    var parity: ParityClient {
        get { self[ParityClient.self] }
        set { self[ParityClient.self] = newValue }
    }
}
