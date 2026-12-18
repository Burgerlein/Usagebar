import Foundation

/// Vertical placement of chart end labels.
public enum LabelLayout {
    /// Moves label positions apart so neighbors are at least `minGap` apart and all lie in `range`, moving them
    /// as little as possible: overlapping labels form a cluster centered on the mean of their wished positions.
    /// When the labels cannot fit, they spread evenly over `range`. The result keeps the input order.
    public static func nudge(_ ys: [Double], minGap: Double, range: ClosedRange<Double>) -> [Double] {
        guard !ys.isEmpty else { return [] }
        let order = ys.indices.sorted { ys[$0] < ys[$1] }
        if Double(ys.count - 1) * minGap > range.upperBound - range.lowerBound {
            let step = ys.count > 1 ? (range.upperBound - range.lowerBound) / Double(ys.count - 1) : 0
            var result = ys
            for (rank, index) in order.enumerated() { result[index] = range.lowerBound + Double(rank) * step }
            return result
        }

        struct Cluster { var sum: Double; var count: Int; var start = 0.0 }
        func place(_ c: inout Cluster) {
            let span = Double(c.count - 1) * minGap
            let wished = c.sum / Double(c.count) - span / 2
            c.start = min(max(wished, range.lowerBound), range.upperBound - span)
        }
        var clusters: [Cluster] = []
        for index in order {
            var next = Cluster(sum: ys[index], count: 1)
            place(&next)
            while let previous = clusters.last,
                  next.start < previous.start + Double(previous.count - 1) * minGap + minGap {
                clusters.removeLast()
                next = Cluster(sum: previous.sum + next.sum, count: previous.count + next.count)
                place(&next)
            }
            clusters.append(next)
        }
        var result = ys
        var rank = 0
        for c in clusters {
            for i in 0..<c.count {
                result[order[rank]] = c.start + Double(i) * minGap
                rank += 1
            }
        }
        return result
    }
}
