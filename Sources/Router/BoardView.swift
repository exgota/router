import RouterCore
import SwiftUI

/// The panel: one row per speaker, with the apps that play there.
struct BoardView: View {
    /// What a drawer shows: how loud a speaker is, or a browser's tabs.
    enum Opened: Hashable {
        case speaker(Speaker.ID)
        case browser(BoardApp.ID)
    }

    struct Drag: Equatable {
        let item: BoardItem
        /// From the pointer to the middle of the icon, taken when the drag started.
        let grip: CGSize
        var pointer: CGPoint
        var target: Placement?
        var tilt: Double = 0
        var center: CGPoint { CGPoint(x: pointer.x + grip.width, y: pointer.y + grip.height) }
    }

    let board: RoutingBoard
    var notice: Notice?
    /// Glides from this app to another speaker until someone drags something.
    var hint: BoardApp.ID?
    /// Opened without a click, to show a browser's tabs.
    var opened: Opened?
    var act: (Notice.Action) -> Void = { _ in }
    var setUpBrowser: (BoardApp.ID) -> Void = { _ in }
    var heightChanged: (CGFloat) -> Void = { _ in }
    var close: () -> Void = {}

    @State private var chipWidth: CGFloat = EverythingElseChip.initialWidth
    @State var open: Opened?
    @State var drag: Drag?
    /// The icon that was just dropped stays on top until it has landed.
    @State private var landing: BoardItem?
    @State private var pressed: BoardItem?
    @State private var hovered: BoardItem?
    @State private var ignoresGesture = false
    @State var selection: BoardItem?
    @FocusState private var hasFocus: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private var rows: [BoardRow] { board.rows(moving: drag?.item, to: drag?.target) }

    var body: some View {
        let rows = rows
        let layout = BoardLayout(rows: rows, resting: board.rows(), chipWidth: chipWidth, drawer: drawer, noticeHeight: notice?.height ?? 0)
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    SpeakerRow(row: row, iconLines: layout.rows.first { $0.id == row.id }?.iconLines ?? 1,
                               isTarget: isTarget(row), isFirst: row.id == rows.first?.id,
                               click: { toggle(.speaker(row.id)) }) {
                        drawer(in: row)
                    }
                }
                if let notice { NoticeStrip(notice: notice, isFirst: rows.isEmpty, act: act).animation(motion, value: notice.title) }
            }
            .background(Style.panel)
            .clipShape(.rect(cornerRadius: Style.corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Style.corner, style: .continuous).strokeBorder(Style.edge, lineWidth: 1)
            }

            ForEach(items(in: layout), id: \.self) { item in
                tile(item, layout, isInRow: rows.contains { $0.items.contains(item) })
            }
            if let hint, drag == nil, pressed == nil, !reducesMotion, let from = layout.items[.app(hint)],
               let to = hintTarget(from: from, layout) {
                DragHint(item: .app(hint), from: CGPoint(x: from.midX, y: from.midY), to: to).zIndex(4)
            }
        }
        .frame(width: BoardLayout.width, height: layout.height, alignment: .topLeading)
        .animation(motion, value: layout.height)
        .onChange(of: layout.height, initial: true) { heightChanged(layout.height) }
        .contentShape(.rect)
        .coordinateSpace(.named("board"))
        .gesture(gesture(layout))
        .onContinuousHover(coordinateSpace: .named("board")) { phase in
            guard drag == nil else { return }
            if case let .active(point) = phase { hovered = layout.item(at: point) } else { hovered = nil }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($hasFocus)
        .onAppear { hasFocus = true }
        .onChange(of: opened, initial: true) { if let opened { open = opened } }
        .onKeyPress(phases: .down, action: press)
        .environment(\.colorScheme, .dark)
        .background(alignment: .topLeading) { chipMeasure }
    }

    private var motion: Animation? { reducesMotion ? nil : Style.settle }

    // MARK: - Icons

    /// With a tab that is on its way back into a closed browser.
    private func items(in layout: BoardLayout) -> [BoardItem] {
        Set(layout.items.keys).union([drag?.item, landing].compactMap(\.self)).sorted { key($0) < key($1) }
    }

    private func key(_ item: BoardItem) -> String {
        switch item {
        case .everythingElse: ""
        case let .app(id), let .tab(id): id
        }
    }

    private func isDimmed(_ item: BoardItem) -> Bool {
        switch item {
        case .everythingElse: false
        case .app(BoardApp.tune): false
        case let .app(id): board.apps.first { $0.id == id }?.isPlaying == false
        case let .tab(id): board.tab(id)?.isPlaying == false
        }
    }

    private func tile(_ item: BoardItem, _ layout: BoardLayout, isInRow: Bool) -> some View {
        let isHeld = drag?.item == item
        let isDimmed = isDimmed(item)
        // A tab whose browser is closed goes into the browser's icon.
        let isInside = layout.items[item] == nil && !isHeld
        let frame = layout.items[item] ?? browserFrame(of: item, layout)
        let center = isHeld ? drag!.center : CGPoint(x: frame.midX, y: frame.midY)
        return Group {
            switch item {
            case .everythingElse:
                EverythingElseChip(isTarget: drag?.target == .everythingElse, isHeld: isHeld)
            case let .app(id):
                AppIcon(id: id)
                    .opacity(isDimmed && !isHeld ? 0.5 : 1)
                    .overlay(alignment: .bottomTrailing) { TabCount(count: board.tabsInside(id).count) }
            case let .tab(id):
                TabIcon(tab: board.tab(id), showsBrowser: isInRow || isHeld)
                    .opacity(isDimmed && !isHeld ? 0.5 : 1)
            }
        }
        .opacity(isInside ? 0 : 1)
        .overlay {
            if selection == item {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Style.accent, lineWidth: 2)
                    .padding(-2)
            }
        }
        .scaleEffect(isInside ? 0.4 : isHeld ? 1.12 : pressed == item ? 0.97 : 1)
        .rotationEffect(.degrees(isHeld && !reducesMotion ? drag!.tilt : 0))
        .shadow(color: .black.opacity(isHeld ? 0.5 : 0), radius: isHeld ? 7 : 0, y: isHeld ? 6 : 0)
        .offset(y: hovered == item && drag == nil && pressed == nil && !reducesMotion ? -1.5 : 0)
        .animation(Style.hover, value: isHeld)
        .animation(Style.hover, value: hovered)
        .animation(Style.hover, value: pressed)
        .animation(.interactiveSpring(response: 0.3, dampingFraction: 0.7), value: drag?.tilt)
        // Without this the tilt's spring also animates the position, and the icon trails the pointer.
        .geometryGroup()
        .position(center)
        // Under the pointer there is no animation; everywhere else icons spring to their place.
        .animation(isHeld ? nil : motion, value: center)
        .zIndex(isHeld ? 3 : landing == item ? 2 : hovered == item ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name(of: item))
        .accessibilityValue(describe(item))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { click(item) }
        .accessibilityActions {
            ForEach(board.rows().filter(\.isConnected)) { row in
                Button("Play on \(row.speaker.name)") { board.move(item, to: .speaker(row.id)) }
            }
        }
    }

    private var chipMeasure: some View {
        EverythingElseChip(isTarget: false, isHeld: false)
            .fixedSize()
            .hidden()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chipWidth = $0 }
            .accessibilityHidden(true)
    }

    private func name(of item: BoardItem) -> String {
        switch item {
        case .everythingElse: EverythingElseChip.title
        case let .app(id): board.apps.first { $0.id == id }?.name ?? id
        case let .tab(id): board.tab(id)?.title ?? ""
        }
    }

    private func describe(_ item: BoardItem) -> String {
        guard let row = board.rows().first(where: { contains(item, in: $0) }) else { return "" }
        if case let .tab(id) = item, !row.items.contains(item) {
            return "with \(name(of: .app(board.tab(id)?.browser ?? ""))) on \(row.speaker.name)"
        }
        return "on \(row.speaker.name)"
    }

    /// A tab that was not pulled out counts as being where its browser is.
    private func contains(_ item: BoardItem, in row: BoardRow) -> Bool {
        if row.items.contains(item) { return true }
        guard case let .tab(id) = item, let tab = board.tab(id), board.separateSpeaker(of: tab) == nil else { return false }
        return row.items.contains(.app(tab.browser))
    }

    private func browserFrame(of item: BoardItem, _ layout: BoardLayout) -> CGRect {
        guard case let .tab(id) = item, let tab = board.tab(id) else { return .zero }
        return layout.items[.app(tab.browser)] ?? .zero
    }

    // MARK: - Dragging

    private func isTarget(_ row: BoardRow) -> Bool {
        guard let target = drag?.target else { return false }
        return target == .speaker(row.id)
    }

    private func gesture(_ layout: BoardLayout) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("board"))
            .onChanged { value in
                guard !ignoresGesture else { return }
                hasFocus = true
                selection = nil
                if drag != nil { return track(value, layout) }
                let item = pressed ?? layout.item(at: value.startLocation)
                pressed = item
                // A click with a slightly shaky hand is still a click.
                guard let item, let frame = layout.items[item],
                      hypot(value.translation.width, value.translation.height) > 4 else { return }
                pressed = nil
                hovered = nil
                board.pickUp(item)
                // Picked up by its title, a tab's icon jumps under the pointer.
                let isOnIcon = frame.insetBy(dx: -5, dy: -5).contains(value.startLocation)
                drag = Drag(item: item,
                            grip: isOnIcon ? CGSize(width: frame.midX - value.location.x, height: frame.midY - value.location.y) : .zero,
                            pointer: value.location)
                track(value, layout)
            }
            .onEnded { value in
                defer { ignoresGesture = false; pressed = nil }
                guard !ignoresGesture else { return }
                if let drag {
                    drop(drag, commits: true)
                } else if hypot(value.translation.width, value.translation.height) <= 4 {
                    tap(value.startLocation, layout)
                }
            }
    }

    /// The nearest other speaker, preferably the one below.
    private func hintTarget(from icon: CGRect, _ layout: BoardLayout) -> CGPoint? {
        guard let index = layout.rows.firstIndex(where: { $0.frame.contains(CGPoint(x: icon.midX, y: icon.midY)) }) else { return nil }
        let others = layout.rows.indices.filter { $0 != index && board.connected.contains(layout.rows[$0].id) }
        guard let next = others.first(where: { $0 > index }) ?? others.last else { return nil }
        return CGPoint(x: BoardLayout.width - BoardLayout.sideInset - BoardLayout.iconSize / 2, y: layout.rows[next].head.midY + BoardLayout.rowPadding / 2)
    }

    private func track(_ value: DragGesture.Value, _ layout: BoardLayout) {
        guard var next = drag else { return }
        next.pointer = value.location
        next.tilt = max(-7, min(7, value.velocity.width / 160))
        next.target = target(for: next, layout)
        drag = next
    }

    private func target(for drag: Drag, _ layout: BoardLayout) -> Placement? {
        if board.canMove(drag.item, to: .everythingElse), let chip = layout.items[.everythingElse], chip.contains(drag.pointer) {
            return .everythingElse
        }
        guard let row = layout.row(at: drag.pointer), board.canMove(drag.item, to: .speaker(row)) else { return nil }
        return .speaker(row)
    }

    private func drop(_ drag: Drag, commits: Bool) {
        landing = drag.item
        if commits, let target = drag.target { board.move(drag.item, to: target) }
        self.drag = nil
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            if landing == drag.item { landing = nil }
        }
    }

    private func tap(_ point: CGPoint, _ layout: BoardLayout) {
        if let item = layout.item(at: point) { return click(item) }
        if let row = layout.rows.first(where: { $0.head.contains(point) }) { toggle(.speaker(row.id)) }
    }

    // MARK: - The drawer

    /// A browser opens its tabs. Everything else opens the volume of the speaker it plays on: how loud
    /// an app is compared to others is the app's own business.
    private func click(_ item: BoardItem) {
        board.pickUp(item)
        if case let .app(id) = item, board.browsers[id] != nil || BrowserSetup.supports(id) { return toggle(.browser(id)) }
        guard let row = board.rows().first(where: { $0.items.contains(item) }) else { return }
        toggle(.speaker(row.id))
    }

    private func toggle(_ target: Opened) {
        open = open == target ? nil : target
    }

    /// It holds still during a drag, so nothing shifts under the pointer.
    private var drawer: BoardLayout.Drawer? {
        let rows = board.rows()
        switch open {
        case let .speaker(id): return rows.first { $0.id == id && $0.isConnected }.map { .init(row: $0.id) }
        case let .browser(id):
            let tabs = board.listedTabs(in: id, atMost: BoardLayout.Drawer.mostTabs)
            return rows.first { $0.items.contains(.app(id)) }.map {
                .init(row: $0.id, tabs: tabs.map(\.id), unlisted: board.tabsInside(id).count - tabs.count)
            }
        case nil: return nil
        }
    }

    @ViewBuilder
    private func drawer(in row: BoardRow) -> some View {
        if let drawer, drawer.row == row.id {
            switch open {
            case let .speaker(id):
                VolumeSlider(speaker: row.speaker.name, level: board.volume(of: id)) { board.setVolume($0, of: id) }
            case let .browser(id):
                VStack(spacing: 0) {
                    ForEach(drawer.tabs, id: \.self) { tab in
                        TabLine(title: name(of: .tab(tab)), stuck: board.stuckTabs[tab], isInTheWay: board.isInTheWay(tab),
                                isHeld: drag?.item == .tab(tab), isHovered: hovered == .tab(tab) && drag == nil) { board.reload(tab) }
                    }
                    if board.browsers[id] == nil {
                        BrowserLine(text: "Send each tab to its own speaker.") {
                            Button("Set up") { setUpBrowser(id) }.buttonStyle(ChipButtonStyle())
                                .accessibilityLabel("Set up tabs for \(name(of: .app(id)))")
                        }
                    } else if drawer.tabs.isEmpty {
                        BrowserLine(text: "Tabs show up here when they play something.") {}
                    } else if drawer.unlisted > 0 {
                        BrowserLine(text: "\(drawer.unlisted) more, shown when they play.") {}
                    }
                }
            case nil: EmptyView()
            }
        }
    }

    // MARK: - Keyboard

    /// Left and right choose an icon, up and down move it to another speaker, return opens what is under it.
    private func press(_ key: KeyPress) -> KeyPress.Result {
        let rows = board.rows()
        let order = rows.flatMap { row in
            row.items + (drawer?.row == row.id ? drawer?.tabs ?? [] : []).map { BoardItem.tab($0) }
        }
        switch key.key {
        case .escape:
            if let drag {
                ignoresGesture = true
                drop(drag, commits: false)
            } else if open != nil {
                open = nil
            } else {
                close()
            }
        case .leftArrow, .rightArrow, .tab:
            guard !order.isEmpty else { return .handled }
            let backwards = key.key == .leftArrow || key.modifiers.contains(.shift)
            let index = selection.flatMap(order.firstIndex) ?? (backwards ? 0 : -1)
            selection = order[(index + (backwards ? -1 : 1) + order.count) % order.count]
        case .upArrow, .downArrow:
            let connected = rows.filter(\.isConnected)
            guard let selection, let index = connected.firstIndex(where: { contains(selection, in: $0) })
            else { return .handled }
            let next = index + (key.key == .upArrow ? -1 : 1)
            if connected.indices.contains(next) { board.move(selection, to: .speaker(connected[next].id)) }
        case .return, .space:
            if let selection { click(selection) }
        default: return .ignored
        }
        return .handled
    }
}
