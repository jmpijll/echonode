import Foundation

/// Word-level damage analysis for long-form transcripts built from known
/// clips: which errors a long recording adds on top of what the same clips
/// score on their own, and where words are duplicated or dropped.
enum LongFormAnalysis {
    enum Op: Equatable {
        case match(ref: Int, hyp: Int)
        case substitution(ref: Int, hyp: Int)
        case deletion(ref: Int)
        case insertion(hyp: Int, beforeRef: Int)
    }

    /// Minimum edit alignment over word tokens. Ties prefer a match or
    /// substitution over a deletion over an insertion, so the result is
    /// deterministic.
    static func align(ref: [String], hyp: [String]) -> [Op] {
        let n = ref.count
        let m = hyp.count
        var cost = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in 0 ... n {
            cost[i][0] = i
        }
        for j in 0 ... m {
            cost[0][j] = j
        }
        if n > 0, m > 0 {
            for i in 1 ... n {
                for j in 1 ... m {
                    let diagonal = cost[i - 1][j - 1] + (ref[i - 1] == hyp[j - 1] ? 0 : 1)
                    cost[i][j] = min(diagonal, cost[i - 1][j] + 1, cost[i][j - 1] + 1)
                }
            }
        }
        var ops: [Op] = []
        var i = n
        var j = m
        while i > 0 || j > 0 {
            if i > 0, j > 0 {
                let same = ref[i - 1] == hyp[j - 1]
                if cost[i][j] == cost[i - 1][j - 1] + (same ? 0 : 1) {
                    ops.append(same ? .match(ref: i - 1, hyp: j - 1) : .substitution(ref: i - 1, hyp: j - 1))
                    i -= 1
                    j -= 1
                    continue
                }
            }
            if i > 0, cost[i][j] == cost[i - 1][j] + 1 {
                ops.append(.deletion(ref: i - 1))
                i -= 1
            } else {
                ops.append(.insertion(hyp: j - 1, beforeRef: i))
                j -= 1
            }
        }
        return ops.reversed()
    }

    /// Errors charged to each reference word: a substitution or deletion
    /// counts against its own word, an insertion against the word that follows
    /// it (the last word when the insertion trails the text).
    static func errorsPerReferenceWord(ref: [String], ops: [Op]) -> [Int] {
        var errors = [Int](repeating: 0, count: ref.count)
        for op in ops {
            switch op {
            case .match:
                continue
            case let .substitution(refIndex, _), let .deletion(refIndex):
                errors[refIndex] += 1
            case let .insertion(_, beforeRef):
                if !ref.isEmpty {
                    errors[min(beforeRef, ref.count - 1)] += 1
                }
            }
        }
        return errors
    }

    struct Damage {
        /// An inserted run that repeats the words next to it.
        var duplicates: [Event] = []
        /// Three or more consecutive reference words missing from the text.
        var drops: [Event] = []
    }

    struct Event {
        /// Index into the reference words where the event sits.
        let refIndex: Int
        /// Words inserted (duplicate) or missing (drop).
        let length: Int
        let words: [String]
    }

    static let minimumDropRun = 3
    static let maximumDuplicateRun = 8

    static func damage(ref _: [String], hyp: [String], ops: [Op]) -> Damage {
        var result = Damage()
        var index = 0
        while index < ops.count {
            switch ops[index] {
            case let .insertion(first, beforeRef):
                var end = index
                var last = first
                while end + 1 < ops.count, case let .insertion(next, _) = ops[end + 1] {
                    end += 1
                    last = next
                }
                let run = Array(hyp[first ... last])
                if run.count <= maximumDuplicateRun, repeatsNeighbour(run, in: hyp, from: first, through: last) {
                    result.duplicates.append(Event(refIndex: beforeRef, length: run.count, words: run))
                }
                index = end + 1
            case let .deletion(first):
                var end = index
                var count = 1
                while end + 1 < ops.count, case .deletion = ops[end + 1] {
                    end += 1
                    count += 1
                }
                if count >= minimumDropRun {
                    result.drops.append(Event(refIndex: first, length: count, words: []))
                }
                index = end + 1
            default:
                index += 1
            }
        }
        return result
    }

    /// Whether an inserted run equals (within one word for runs of four or
    /// more) the words right before or right after it in the transcript.
    private static func repeatsNeighbour(_ run: [String], in hyp: [String], from first: Int, through last: Int) -> Bool {
        let tolerance = run.count >= 4 ? 1 : 0
        if first >= run.count {
            let before = Array(hyp[(first - run.count) ..< first])
            if WER.levenshtein(run, before) <= tolerance {
                return true
            }
        }
        if last + run.count < hyp.count {
            let after = Array(hyp[(last + 1) ... (last + run.count)])
            if WER.levenshtein(run, after) <= tolerance {
                return true
            }
        }
        return false
    }
}
