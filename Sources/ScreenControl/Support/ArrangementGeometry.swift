import Foundation

enum ArrangementGeometry {
    /// Snap a moved display to the nearest edge, with a shared edge of at least one point.
    static func snapped(_ moved: Frame, to others: [Frame]) -> Frame {
        guard !others.isEmpty else { return moved }
        var best: (Double, Frame)?
        for other in others {
            let vertical = min(max(moved.y, other.y - moved.height + 1), other.y + other.height - 1)
            let horizontal = min(max(moved.x, other.x - moved.width + 1), other.x + other.width - 1)
            let candidates = [
                Frame(x: other.x - moved.width, y: vertical, width: moved.width, height: moved.height),
                Frame(x: other.x + other.width, y: vertical, width: moved.width, height: moved.height),
                Frame(x: horizontal, y: other.y - moved.height, width: moved.width, height: moved.height),
                Frame(x: horizontal, y: other.y + other.height, width: moved.width, height: moved.height)
            ]
            for candidate in candidates where !others.contains(where: { candidate.rect.intersection($0.rect).width > 0.5 && candidate.rect.intersection($0.rect).height > 0.5 }) {
                let distance = hypot(candidate.x - moved.x, candidate.y - moved.y)
                if best == nil || distance < best!.0 { best = (distance, candidate) }
            }
        }
        return best?.1 ?? moved
    }

    static func validate(_ displays: [DisplayInfo]) throws {
        guard !displays.isEmpty, displays.filter(\.isMain).count == 1 else {
            throw ScreenControlError.message("Choose exactly one primary display.")
        }
        for display in displays {
            let f = display.frame
            guard [f.x, f.y, f.width, f.height].allSatisfy(\.isFinite), f.width > 0, f.height > 0,
                  abs(f.x) < Double(Int32.max) / 2, abs(f.y) < Double(Int32.max) / 2 else {
                throw ScreenControlError.message("The display arrangement contains invalid coordinates.")
            }
        }
        guard Set(displays.map(\.id)).count == displays.count else { throw ScreenControlError.message("A display appears more than once.") }
        var visited: Set<String> = [displays[0].id]
        var changed = true
        while changed {
            changed = false
            for display in displays where !visited.contains(display.id) {
                if displays.contains(where: { visited.contains($0.id) && adjacent(display.frame, $0.frame) }) {
                    visited.insert(display.id); changed = true
                }
            }
        }
        guard visited.count == displays.count else { throw ScreenControlError.message("Keep all screens touching along an edge.") }
        for i in displays.indices {
            for j in displays.indices where j > i {
                let overlap = displays[i].frame.rect.intersection(displays[j].frame.rect)
                if !overlap.isNull && overlap.width > 0.5 && overlap.height > 0.5 {
                    throw ScreenControlError.message("Displays cannot overlap. Drag them beside each other.")
                }
            }
        }
    }

    private static func adjacent(_ a: Frame, _ b: Frame) -> Bool {
        let verticalOverlap = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        let horizontalOverlap = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        return ((abs(a.x + a.width - b.x) < 1 || abs(b.x + b.width - a.x) < 1) && verticalOverlap > 0) ||
               ((abs(a.y + a.height - b.y) < 1 || abs(b.y + b.height - a.y) < 1) && horizontalOverlap > 0)
    }
}
