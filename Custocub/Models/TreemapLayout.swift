import Foundation

enum TreemapLayout {
    /// Squarified treemap. Weights are positive and sorted from largest to smallest.
    static func rectangles(for weights: [Double], in bounds: CGRect) -> [CGRect] {
        guard !weights.isEmpty, bounds.width > 0, bounds.height > 0 else { return [] }

        // Suffix sums keep the remaining weight accurate even when one item dominates the map.
        var remainingWeights = weights
        for index in weights.indices.dropLast().reversed() {
            remainingWeights[index] += remainingWeights[index + 1]
        }

        var result: [CGRect] = []
        result.reserveCapacity(weights.count)
        var remaining = bounds
        var start = 0
        while start < weights.count {
            let vertical = remaining.width >= remaining.height
            let side = vertical ? remaining.height : remaining.width
            let depth = vertical ? remaining.width : remaining.height
            let scale = depth / side / remainingWeights[start]
            var end = start + 1
            var sum = weights[start]
            while end < weights.count {
                let nextSum = sum + weights[end]
                guard aspectRatio(largest: weights[start], smallest: weights[end], sum: nextSum, scale: scale)
                    <= aspectRatio(largest: weights[start], smallest: weights[end - 1], sum: sum, scale: scale) else { break }
                end += 1
                sum = nextSum
            }

            let thickness = end == weights.count ? depth : depth * (sum / remainingWeights[start])
            let origin = vertical ? remaining.minY : remaining.minX
            var offset = origin
            for index in start..<end {
                let edge = index == end - 1 ? origin + side : min(origin + side, offset + side * (weights[index] / sum))
                let length = edge - offset
                result.append(vertical
                    ? CGRect(x: remaining.minX, y: offset, width: thickness, height: length)
                    : CGRect(x: offset, y: remaining.minY, width: length, height: thickness))
                offset = edge
            }

            // Compute the tail directly rather than subtracting two nearly equal values.
            if end < weights.count {
                let tail = depth * (remainingWeights[end] / remainingWeights[start])
                if vertical {
                    remaining = CGRect(x: remaining.maxX - tail, y: remaining.minY, width: tail, height: side)
                } else {
                    remaining = CGRect(x: remaining.minX, y: remaining.maxY - tail, width: side, height: tail)
                }
            }
            start = end
        }
        return result
    }

    private static func aspectRatio(largest: Double, smallest: Double, sum: Double, scale: Double) -> Double {
        let thickness = scale * sum
        return max(thickness * (sum / smallest), (largest / sum) / thickness)
    }
}
