import SwiftData

/// A saved, named rewrite instruction (M16, "Transforms") — the same kind
/// of instruction Command Mode's spoken flow already runs, but stored so it
/// can be triggered from the menu bar (`CommandModeCoordinator.runTransform`)
/// without speaking it each time.
@Model
final class TransformPreset {
    var name: String
    var instruction: String
    /// Preserves the user's own arrangement order — SwiftData doesn't
    /// guarantee insertion order for a plain unsorted fetch.
    var sortOrder: Int

    init(name: String, instruction: String, sortOrder: Int) {
        self.name = name
        self.instruction = instruction
        self.sortOrder = sortOrder
    }
}
