import Foundation

/// One large download that goes on while the app is in the background or closed.
///
/// iOS runs it, so after a restart of the app the same download is found again.
final class BackgroundDownload: NSObject, Sendable {
    enum Event: Sendable {
        case progress(received: Int64, total: Int64?)
        /// The file is at the destination.
        case finished
        case failed(any Error)
    }

    struct Refused: LocalizedError {
        var status: Int
        var errorDescription: String? { String(localized: "The download was refused (HTTP \(status)).") }
    }

    static let identifier = "sh.xtool.ios.xcode-download"

    let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let destination: URL

    init(destination: URL) {
        self.destination = destination
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(20))
    }

    func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.sessionSendsLaunchEvents = true
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }
}

extension BackgroundDownload: URLSessionDownloadDelegate {
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
        continuation.yield(.progress(received: totalBytesWritten, total: total))
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        // iOS removes the file when this returns.
        do {
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
            guard 200..<300 ~= status else { throw Refused(status: status) }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            continuation.yield(.finished)
        } catch {
            continuation.yield(.failed(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error { continuation.yield(.failed(error)) }
    }
}
