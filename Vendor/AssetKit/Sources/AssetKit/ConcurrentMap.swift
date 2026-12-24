import Foundation

extension Array where Element: Sendable {
    /// Like `map`, but on all cores. Results keep the order of the elements, so what's
    /// compiled from them doesn't depend on which one finishes first.
    func parallelMap<T: Sendable>(_ transform: @escaping @Sendable (Element) throws -> T) async throws -> [T] {
        let width = Swift.max(1, ProcessInfo.processInfo.activeProcessorCount)
        return try await withThrowingTaskGroup(of: (Int, T).self) { group in
            var results = [T?](repeating: nil, count: count)
            var next = 0
            func addNext() {
                guard next < count else { return }
                let index = next
                let element = self[index]
                next += 1
                group.addTask {
                    try Task.checkCancellation()
                    return (index, try transform(element))
                }
            }
            for _ in 0..<width { addNext() }
            while let (index, result) = try await group.next() {
                results[index] = result
                addNext()
            }
            return results.map { $0! }
        }
    }
}
