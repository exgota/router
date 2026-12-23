import RouterCore
import SwiftUI

/// Where everything on the board sits. Every icon is placed from here in one coordinate space, so
/// the icon being dragged is the same view before, during and after the drag.
///
/// The board is a grid. Whatever a row holds comes in lines of one height: its speaker and icons,
/// more icons when they do not fit, a volume slider, tabs. Icons are always the same distance apart.
struct BoardLayout: Equatable {
    static let width: CGFloat = 350
    static let lineHeight: CGFloat = 34
    /// Above a row's first line and below its last.
    static let rowPadding: CGFloat = 10
    static let sideInset: CGFloat = 14
    /// Symbols and tab icons are centered in this, and names, titles and sliders start after it.
    static let symbolWidth: CGFloat = 18
    static let symbolGap: CGFloat = 9
    static let nameInset: CGFloat = sideInset + symbolWidth + symbolGap
    static let nameWidth: CGFloat = 87
    static let iconSize: CGFloat = 32
    /// App icons have this much empty space around them, which counts as part of every distance.
    static let iconMargin: CGFloat = 3
    static let chipHeight: CGFloat = 26
    /// What is seen between two icons, and between "Everything else" and an icon.
    static let gap: CGFloat = 8

    /// What is open under a row: the speaker's volume, or a browser's tabs. A browser without any has
    /// a line that says what to do.
    struct Drawer: Equatable {
        let row: Speaker.ID
        var tabs: [BrowserTab.ID] = []
        /// Tabs that did not fit, which have a line together.
        var unlisted = 0
        var lines: Int { max(1, tabs.count + (unlisted > 0 ? 1 : 0)) }
        /// Keeps the panel shorter than a laptop's screen.
        static let mostTabs = 9
    }

    struct Row: Equatable, Identifiable {
        let id: Speaker.ID
        /// The whole row, with its drawer when that is open.
        let frame: CGRect
        /// Lines of icons, without the drawer.
        let iconLines: Int
        /// The part above the drawer.
        var head: CGRect {
            CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: CGFloat(iconLines) * lineHeight + rowPadding)
        }
    }

    private(set) var rows: [Row] = []
    private(set) var items: [BoardItem: CGRect] = [:]
    /// The lines of an open browser, icon and title together.
    private(set) var tabLines: [BrowserTab.ID: CGRect] = [:]
    private(set) var height: CGFloat = 0

    /// `resting` is the board without the item that is being dragged in its new place. It decides how
    /// tall rows are, so they hold still during a drag.
    init(rows: [BoardRow], resting: [BoardRow], chipWidth: CGFloat, drawer: Drawer?, noticeHeight: CGFloat) {
        var top: CGFloat = 0
        for row in rows {
            let open = drawer?.row == row.id ? drawer : nil
            let iconLines = Self.iconLines(of: resting.first { $0.id == row.id } ?? row, chipWidth: chipWidth)
            let height = CGFloat(iconLines + (open?.lines ?? 0)) * Self.lineHeight + 2 * Self.rowPadding
            self.rows.append(Row(id: row.id, frame: CGRect(x: 0, y: top, width: Self.width, height: height), iconLines: iconLines))
            place(row, top: top + Self.rowPadding, lines: iconLines, chipWidth: chipWidth)
            for (index, tab) in (open?.tabs ?? []).enumerated() {
                let line = CGRect(x: 6, y: top + Self.rowPadding + CGFloat(iconLines + index) * Self.lineHeight,
                                  width: Self.width - 12, height: Self.lineHeight)
                tabLines[tab] = line
                // A tab that is held over another speaker already has its place there.
                if items[.tab(tab)] == nil {
                    items[.tab(tab)] = CGRect(x: Self.sideInset + (Self.symbolWidth - Self.iconSize) / 2,
                                              y: line.midY - Self.iconSize / 2, width: Self.iconSize, height: Self.iconSize)
                }
            }
            top += height
        }
        height = top + noticeHeight
    }

    private static let right = width - sideInset + iconMargin
    private static let step = iconSize + gap - 2 * iconMargin

    /// The room for icons on a line, which only on the first one is shared with "Everything else".
    private static func room(onFirstLineOf row: BoardRow, _ chipWidth: CGFloat) -> CGFloat {
        right - nameInset - nameWidth - (row.hasEverythingElse ? chipWidth + gap - iconMargin : 0)
    }

    private static func capacity(_ room: CGFloat) -> Int { max(1, Int((room - iconSize) / step) + 1) }

    private static func iconLines(of row: BoardRow, chipWidth: CGFloat) -> Int {
        let more = row.apps.count + row.tabs.count - capacity(room(onFirstLineOf: row, chipWidth))
        let perLine = capacity(right - nameInset - nameWidth)
        return more > 0 ? 1 + (more + perLine - 1) / perLine : 1
    }

    /// Icons line up on the right. Only an icon held over a full row moves the last line closer together.
    private mutating func place(_ row: BoardRow, top: CGFloat, lines: Int, chipWidth: CGFloat) {
        var waiting = row.items.filter { $0 != .everythingElse }[...]
        for line in 0 ..< lines {
            let room = line == 0 ? Self.room(onFirstLineOf: row, chipWidth) : Self.right - Self.nameInset - Self.nameWidth
            let icons = line == lines - 1 ? waiting : waiting.prefix(Self.capacity(room))
            waiting = waiting.dropFirst(icons.count)
            let gaps = CGFloat(max(0, icons.count - 1))
            let step = gaps > 0 ? min(Self.step, (room - Self.iconSize) / gaps) : 0
            let midY = top + (CGFloat(line) + 0.5) * Self.lineHeight
            var x = icons.isEmpty ? Self.width - Self.sideInset + Self.gap - Self.iconMargin : Self.right - Self.iconSize - step * gaps
            if line == 0, row.hasEverythingElse {
                items[.everythingElse] = CGRect(x: x - Self.gap + Self.iconMargin - chipWidth, y: midY - Self.chipHeight / 2,
                                                width: chipWidth, height: Self.chipHeight)
            }
            for item in icons {
                items[item] = CGRect(x: x, y: midY - Self.iconSize / 2, width: Self.iconSize, height: Self.iconSize)
                x += step
            }
        }
    }

    func row(at point: CGPoint) -> Speaker.ID? {
        guard point.x > -24, point.x < Self.width + 24 else { return nil }
        return rows.first { $0.frame.minY <= point.y && point.y < $0.frame.maxY }?.id
    }

    /// The item under the pointer, or a little beside it. Between two icons the nearer one wins.
    func item(at point: CGPoint) -> BoardItem? {
        items.filter { $0.value.insetBy(dx: -3, dy: -5).contains(point) && tabLines[$0.key] == nil }
            .min { distance(point, $0.value) < distance(point, $1.value) }?.key
            ?? tabLines.first { $0.value.contains(point) }.map { .tab($0.key) }
    }

    private func distance(_ point: CGPoint, _ frame: CGRect) -> CGFloat {
        hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
    }
}

private extension [BrowserTab.ID: CGRect] {
    subscript(item: BoardItem) -> CGRect? {
        if case let .tab(id) = item { self[id] } else { nil }
    }
}
