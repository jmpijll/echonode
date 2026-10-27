import Foundation

/// Monotonic alignment of complete normalized words. Sparse LCS avoids a
/// transcript-sized matrix; a bounded fallback handles pathological repeats.
nonisolated enum MeetingWordAlignment {
    private struct Node {
        let transcriptIndex: Int
        let timingIndex: Int
        let previous: Int?
    }

    private struct Tail {
        let timingIndex: Int
        let nodeIndex: Int
    }

    static func align(transcript: [String], timed: [String]) -> [Int?] {
        var positions: [String: [Int]] = [:]
        for (index, word) in timed.enumerated() where !word.isEmpty {
            positions[word, default: []].append(index)
        }
        var remaining = 1_000_000
        for word in transcript where !word.isEmpty {
            let count = positions[word]?.count ?? 0
            guard count <= remaining else { return greedy(transcript: transcript, positions: positions) }
            remaining -= count
        }
        var nodes: [Node] = []
        var tails: [Tail] = []
        for (index, word) in transcript.enumerated() where !word.isEmpty {
            for timing in (positions[word] ?? []).reversed() {
                let slot = lowerBound(tails.map(\\.timingIndex), timing)
                if slot < tails.count, tails[slot].timingIndex == timing {
                    continue
                }
                let previous = slot > 0 ? tails[slot - 1].nodeIndex : nil
                nodes.append(Node(transcriptIndex: index, timingIndex: timing, previous: previous))
                let tail = Tail(timingIndex: timing, nodeIndex: nodes.count - 1)
                if slot == tails.count {
                    tails.append(tail)
                } else {
                    tails[slot] = tail
                }
            }
        }
        var matches = [Int?](repeating: nil, count: transcript.count)
        var node = tails.last?.nodeIndex
        while let index = node {
            let match = nodes[index]
            matches[match.transcriptIndex] = match.timingIndex
            node = match.previous
        }
        return matches
    }

    private static func greedy(transcript: [String], positions: [String: [Int]]) -> [Int?] {
        var next = 0
        return transcript.map { word in
            guard !word.isEmpty, let candidates = positions[word] else { return nil }
            let index = lowerBound(candidates, next)
            guard index < candidates.count else { return nil }
            next = candidates[index] + 1
            return candidates[index]
        }
    }

    private static func lowerBound(_ values: [Tail], _ target: Int) -> Int {
        var low = 0
        var high = values.count
        while low < high {
            let middle = low + (high - low) / 2
            if values[middle].timingIndex < target {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    private static func lowerBound(_ values: [Int], _ target: Int) -> Int {
        var low = 0
        var high = values.count
        while low < high {
            let middle = low + (high - low) / 2
            if values[middle] < target {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}
