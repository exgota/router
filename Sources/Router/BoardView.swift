import RouterCore
import SwiftUI

/// The panel: one row per speaker, with the apps that play there.
struct BoardView: View {
    /// What the volume drawer controls.
    enum VolumeTarget: Hashable {
        case app(BoardApp.ID)
        case tab(BrowserTab.ID)
        case speaker(Speaker.ID)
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
    var opened: VolumeTarget?
    var act: (Notice.Action) -> Void = { _ in }
    var setUpBrowser: (BoardApp.ID) -> Void = { _ in }
    var heightChanged: (CGFloat) -> Void = { _ in }
    var close: () -> Void = {}

    @State private var chipWidth: CGFloat = 101
    @State var volume: VolumeTarget?
    @State var drag: Drag?
    /// The icon that was just dropped stays on top until it has landed.
    @State private var landing: BoardItem?
    @State private var pressed: BoardItem?
    @State private var hovered: BoardItem?
    @State private var ignoresGesture = false
    @State var selection: BoardItem?
    @State private var speakerVolume: Float = 0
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
                               isTarget: isTarget(row), isFirst: row.id == rows.first?.id) {
                        volumeDrawer(in: row)
                    }
                }
                if let notice { NoticeStrip(notice: notice, act: act).animation(motion, value: notice.title) }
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
        .onChange(of: opened, initial: true) { if let opened { volume = opened } }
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
        .accessibilityAction { toggleVolume(for: item) }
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
        switch item {
        case .everythingElse: return "on \(row.speaker.name)"
        case let .tab(id) where !row.items.contains(item):
            return "with \(name(of: .app(board.tab(id)?.browser ?? ""))) on \(row.speaker.name)"
        case let .app(id), let .tab(id):
            return "on \(row.speaker.name), volume \(Int((board.volume(of: id) * 100).rounded())) percent"
        }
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
        if let item = layout.item(at: point) { return toggleVolume(for: item) }
        guard let head = layout.rows.first(where: { $0.head.contains(point) }),
              let row = board.rows().first(where: { $0.id == head.id }), row.isConnected, row.speaker.hasVolume
        else { return }
        toggleVolume(.speaker(row.id))
    }

    // MARK: - Volume

    private func toggleVolume(for item: BoardItem) {
        board.pickUp(item)
        switch item {
        case let .app(id): toggleVolume(.app(id))
        case let .tab(id):
            // Inside its browser a tab has the browser's volume, and that slider is already open.
            guard let tab = board.tab(id), board.separateSpeaker(of: tab) != nil else { return }
            toggleVolume(.tab(id))
        case .everythingElse:
            guard let row = board.rows().first(where: \.hasEverythingElse), row.speaker.hasVolume else { return }
            toggleVolume(.speaker(row.id))
        }
    }

    private func toggleVolume(_ target: VolumeTarget) {
        if case let .speaker(id) = target { speakerVolume = board.backend?.volume(ofSpeaker: id) ?? 0 }
        volume = volume == target ? nil : target
    }

    /// The open drawer. It holds still during a drag, so nothing shifts under the pointer.
    private var drawer: BoardLayout.Drawer? {
        let rows = board.rows()
        switch volume {
        case let .app(id):
            return rows.first { $0.items.contains(.app(id)) }.map {
                .init(row: $0.id, tabs: board.tabsInside(id).map(\.id),
                      offersSetup: board.browsers[id] == nil && BrowserSetup.supports(id))
            }
        case let .tab(id): return rows.first { $0.items.contains(.tab(id)) }.map { .init(row: $0.id) }
        case let .speaker(id): return rows.first { $0.id == id && $0.isConnected }.map { .init(row: $0.id) }
        case nil: return nil
        }
    }

    @ViewBuilder
    private func volumeDrawer(in row: BoardRow) -> some View {
        if let drawer, drawer.row == row.id {
            switch volume {
            case let .app(id):
                VStack(spacing: 0) {
                    volumeSlider(name: name(of: .app(id)), of: id)
                    ForEach(drawer.tabs, id: \.self) { tab in
                        TabLine(title: name(of: .tab(tab)), isStuck: board.stuckTabs[tab] == .page,
                                isHeld: drag?.item == .tab(tab), isHovered: hovered == .tab(tab) && drag == nil)
                    }
                    if drawer.offersSetup { BrowserSetupLine(name: name(of: .app(id))) { setUpBrowser(id) } }
                }
            case let .tab(id):
                volumeSlider(name: name(of: .tab(id)), of: id)
            case let .speaker(id):
                VolumeSlider(name: "Speaker volume", level: speakerVolume) {
                    speakerVolume = $0
                    board.backend?.setVolume($0, ofSpeaker: id)
                }
            case nil: EmptyView()
            }
        }
    }

    private func volumeSlider(name: String, of id: String) -> some View {
        VolumeSlider(name: name, level: board.volume(of: id), loudest: RoutingBoard.loudest) { board.setVolume($0, of: id) }
    }

    // MARK: - Keyboard

    /// Left and right choose an icon, up and down move it to another speaker, return opens its volume.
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
            } else if volume != nil {
                volume = nil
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
            if let selection { toggleVolume(for: selection) }
        default: return .ignored
        }
        return .handled
    }
}
