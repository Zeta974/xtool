/// Sorts like the `qsort` of Apple's C library, a quicksort by Bentley and McIlroy, which moves
/// elements that compare as equal around in its own way. Xcode's palettes have colors in the
/// order that leaves.
///
/// Meant for short arrays: Apple's falls back to another algorithm when the parts it cuts the
/// array into stay very uneven, which this leaves out.
struct DarwinSort<Element> {
    private var items: [Element]
    private let key: (Element) -> Int

    static func sorted(_ items: [Element], by key: @escaping (Element) -> Int) -> [Element] {
        var sort = DarwinSort(items: items, key: key)
        sort.sort(0..<items.count)
        return sort.items
    }

    /// Negative, 0 or positive, like a C comparison function.
    private func compare(_ first: Int, _ second: Int) -> Int {
        key(items[first]) - key(items[second])
    }

    private mutating func sort(_ range: Range<Int>) {
        let count = range.count
        guard count > 7 else {
            insertionSort(range, maximumSwaps: .max)
            return
        }
        items.swapAt(range.lowerBound, pivot(in: range))

        // Elements equal to the pivot gather at both ends, smaller ones follow on the left
        // and larger ones on the right.
        let first = range.lowerBound
        var (equalLeft, left) = (first + 1, first + 1)
        var (equalRight, right) = (range.upperBound - 1, range.upperBound - 1)
        var hasSwapped = false
        while true {
            while left <= right, case let order = compare(left, first), order <= 0 {
                if order == 0 {
                    hasSwapped = true
                    items.swapAt(equalLeft, left)
                    equalLeft += 1
                }
                left += 1
            }
            while left <= right, case let order = compare(right, first), order >= 0 {
                if order == 0 {
                    hasSwapped = true
                    items.swapAt(right, equalRight)
                    equalRight -= 1
                }
                right -= 1
            }
            if left > right { break }
            items.swapAt(left, right)
            hasSwapped = true
            left += 1
            right -= 1
        }

        // The equal ones move to the middle.
        let (smaller, larger) = (left - equalLeft, equalRight - right)
        let movedLeft = min(equalLeft - first, smaller)
        for index in 0..<movedLeft { items.swapAt(first + index, left - movedLeft + index) }
        let movedRight = min(larger, range.upperBound - 1 - equalRight)
        for index in 0..<movedRight { items.swapAt(left + index, range.upperBound - movedRight + index) }

        if !hasSwapped, insertionSort(range, maximumSwaps: 1 + count / 4) { return }
        sort(first..<first + smaller)
        sort(range.upperBound - larger..<range.upperBound)
    }

    /// Returns false when it gave up after more than `maximumSwaps`.
    @discardableResult
    private mutating func insertionSort(_ range: Range<Int>, maximumSwaps: Int) -> Bool {
        var swaps = 0
        for start in range.dropFirst() {
            var index = start
            while index > range.lowerBound, compare(index - 1, index) > 0 {
                items.swapAt(index, index - 1)
                index -= 1
                swaps += 1
                if swaps > maximumSwaps { return false }
            }
        }
        return true
    }

    private func pivot(in range: Range<Int>) -> Int {
        var (low, middle, high) = (range.lowerBound, range.lowerBound + range.count / 2, range.upperBound - 1)
        if range.count > 40 {
            let step = range.count / 8
            low = median(low, low + step, low + 2 * step)
            middle = median(middle - step, middle, middle + step)
            high = median(high - 2 * step, high - step, high)
        }
        return median(low, middle, high)
    }

    private func median(_ first: Int, _ second: Int, _ third: Int) -> Int {
        if compare(first, second) < 0 {
            if compare(second, third) < 0 { return second }
            return compare(first, third) < 0 ? third : first
        }
        if compare(second, third) > 0 { return second }
        return compare(first, third) < 0 ? first : third
    }
}
