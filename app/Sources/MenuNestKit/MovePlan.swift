/// The fewest item moves that turn the menu bar's current order into the wanted one.
///
/// Every move is a real drag in the menu bar, which takes time and can fail, so the plan keeps
/// the longest run of items that are already in the right relative order where they are, and
/// moves only the rest, each next to a neighbour that is already in place.
public enum MovePlan {
    public enum Move<T: Hashable>: Hashable {
        /// Put `item` immediately to the left of `anchor`.
        case leftOf(_ item: T, anchor: T)
        /// Put `item` immediately to the right of `anchor`.
        case rightOf(_ item: T, anchor: T)

        public var item: T {
            switch self {
            case let .leftOf(item, _), let .rightOf(item, _): item
            }
        }
    }

    /// `current` and `wanted` are left to right. Elements of `current` that `wanted` doesn't
    /// mention stay where they are; elements of `wanted` that aren't present are skipped.
    /// Duplicate elements in either list keep their first occurrence.
    public static func moves<T: Hashable>(from current: [T], to wanted: [T]) -> [Move<T>] {
        var seenCurrent = Set<T>()
        let uniqueCurrent = current.filter { seenCurrent.insert($0).inserted }
        var seenWanted = Set<T>()
        let want = wanted.filter { seenCurrent.contains($0) && seenWanted.insert($0).inserted }
        guard want.count > 1 else { return [] }
        let rank = Dictionary(uniqueKeysWithValues: want.enumerated().map { ($1, $0) })
        // The current order of the wanted elements, as ranks in the wanted order.
        let ranks = uniqueCurrent.compactMap { rank[$0] }
        let keep = Set(longestIncreasingSubsequence(ranks).map { want[$0] })

        var order = uniqueCurrent.filter { rank[$0] != nil }
        var placed = keep
        var moves: [Move<T>] = []
        for i in stride(from: want.count - 1, through: 0, by: -1) {
            let item = want[i]
            if placed.contains(item) { continue }
            let move: Move<T>
            if i + 1 < want.count {
                // Its right neighbour is already in place: everything to the right is done.
                move = .leftOf(item, anchor: want[i + 1])
            } else if let last = order.last(where: { $0 != item }) {
                // The rightmost wanted element goes after everything else.
                move = .rightOf(item, anchor: last)
            } else {
                continue
            }
            apply(move, to: &order)
            moves.append(move)
            placed.insert(item)
        }
        return moves
    }

    /// What a move does to an order, for planning and for checking a plan.
    public static func apply<T: Hashable>(_ move: Move<T>, to order: inout [T]) {
        switch move {
        case let .leftOf(item, anchor):
            guard item != anchor, order.contains(anchor) else { return }
            order.removeAll { $0 == item }
            if let i = order.firstIndex(of: anchor) { order.insert(item, at: i) }
        case let .rightOf(item, anchor):
            guard item != anchor, order.contains(anchor) else { return }
            order.removeAll { $0 == item }
            if let i = order.firstIndex(of: anchor) { order.insert(item, at: i + 1) }
        }
    }

    /// Indices into the wanted order (values of `ranks`) forming a longest strictly increasing
    /// subsequence of `ranks`. O(n log n).
    static func longestIncreasingSubsequence(_ ranks: [Int]) -> [Int] {
        var tails: [Int] = []          // index into ranks of the smallest tail for each length
        var previous = [Int](repeating: -1, count: ranks.count)
        for (i, r) in ranks.enumerated() {
            var lo = 0, hi = tails.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if ranks[tails[mid]] < r { lo = mid + 1 } else { hi = mid }
            }
            if lo > 0 { previous[i] = tails[lo - 1] }
            if lo == tails.count { tails.append(i) } else { tails[lo] = i }
        }
        var out: [Int] = []
        var i = tails.last ?? -1
        while i >= 0 {
            out.append(ranks[i])
            i = previous[i]
        }
        return out.reversed()
    }
}
