import SpeakerRouterCore
import SwiftUI

/// Where everything on the board sits. Every icon is placed from here in one coordinate space, so
/// the icon being dragged is the same view before, during and after the drag.
struct BoardLayout: Equatable {
    static let width: CGFloat = 350
    static let rowHeight: CGFloat = 54
    static let volumeHeight: CGFloat = 34
    static let permissionHeight: CGFloat = 52
    static let sideInset: CGFloat = 14
    static let speakerWidth: CGFloat = 120
    static let iconSize: CGFloat = 32
    static let chipHeight: CGFloat = 25
    static let spacing: CGFloat = 5

    struct Row: Equatable, Identifiable {
        let id: Speaker.ID
        /// The whole row, with its volume drawer when that is open.
        let frame: CGRect
        var midY: CGFloat { frame.minY + BoardLayout.rowHeight / 2 }
    }

    private(set) var rows: [Row] = []
    private(set) var items: [BoardItem: CGRect] = [:]
    private(set) var height: CGFloat = 0

    init(rows: [BoardRow], chipWidth: CGFloat, openRow: Speaker.ID?, showsPermission: Bool) {
        var top: CGFloat = 0
        for row in rows {
            let height = Self.rowHeight + (row.id == openRow ? Self.volumeHeight : 0)
            self.rows.append(Row(id: row.id, frame: CGRect(x: 0, y: top, width: Self.width, height: height)))
            place(row, midY: top + Self.rowHeight / 2, chipWidth: chipWidth)
            top += height
        }
        height = top + (showsPermission ? Self.permissionHeight : 0)
    }

    /// Icons line up on the right. A full row moves them closer together instead of growing, so
    /// rows hold still while something is being dragged.
    private mutating func place(_ row: BoardRow, midY: CGFloat, chipWidth: CGFloat) {
        var sizes: [(BoardItem, CGSize)] = row.apps.map { (.app($0.id), CGSize(width: Self.iconSize, height: Self.iconSize)) }
        if row.hasEverythingElse {
            sizes.insert((.everythingElse, CGSize(width: chipWidth, height: Self.chipHeight)), at: 0)
        }
        // App icons have empty space around them; 3 points of it line their edge up with the rest.
        let right = Self.width - Self.sideInset + (row.apps.isEmpty ? 0 : 3)
        let available = right - Self.sideInset - Self.speakerWidth
        let total = sizes.reduce(0) { $0 + $1.1.width }
        // "Everything else" keeps its distance; only icons move over each other.
        let chipGap: CGFloat = row.hasEverythingElse && !row.apps.isEmpty ? 3 : 0
        let gaps = CGFloat(max(0, row.apps.count - 1))
        let step = gaps > 0 ? min(Self.spacing, (available - total - chipGap) / gaps) : 0
        var x = right - total - chipGap - step * gaps
        for (item, size) in sizes {
            items[item] = CGRect(x: x, y: midY - size.height / 2, width: size.width, height: size.height)
            x += size.width + (item == .everythingElse ? chipGap : step)
        }
    }

    func row(at point: CGPoint) -> Speaker.ID? {
        guard point.x > -24, point.x < Self.width + 24 else { return nil }
        return rows.first { $0.frame.minY <= point.y && point.y < $0.frame.maxY }?.id
    }

    /// The item under the pointer. Where icons overlap, the one drawn on top wins.
    func item(at point: CGPoint) -> BoardItem? {
        items.filter { $0.value.insetBy(dx: -3, dy: -5).contains(point) }
            .max { $0.value.minX < $1.value.minX }?.key
    }
}
