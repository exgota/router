import SpeakerRouterCore
import SwiftUI

/// The panel: one row per speaker, with the apps that play there.
struct BoardView: View {
    /// What the volume drawer controls.
    enum VolumeTarget: Hashable {
        case app(BoardApp.ID)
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
    var openPermissionSettings: () -> Void = {}
    var close: () -> Void = {}

    @State private var chipWidth: CGFloat = 113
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
    private var showsPermission: Bool { board.permission != .granted }

    var body: some View {
        let rows = rows
        let layout = BoardLayout(rows: rows, chipWidth: chipWidth, openRow: openRow(in: rows),
                                 showsPermission: showsPermission)
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    SpeakerRow(row: row, isTarget: isTarget(row), isFirst: row.id == rows.first?.id) {
                        volumeDrawer(in: row)
                    }
                }
                if showsPermission { permission }
            }
            .background(Style.panel)
            .clipShape(.rect(cornerRadius: Style.corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Style.corner, style: .continuous).strokeBorder(Style.edge, lineWidth: 1)
            }

            ForEach(items(in: rows), id: \.self) { item in
                tile(item, frame: layout.items[item] ?? .zero, isDimmed: isDimmed(item))
            }
        }
        .frame(width: BoardLayout.width, height: layout.height, alignment: .topLeading)
        .animation(motion, value: layout.height)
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
        .onKeyPress(phases: .down, action: press)
        .environment(\.colorScheme, .dark)
        .background(alignment: .topLeading) { chipMeasure }
    }

    private var motion: Animation? { reducesMotion ? nil : Style.settle }

    // MARK: - Icons

    private func items(in rows: [BoardRow]) -> [BoardItem] {
        rows.flatMap { row in
            (row.hasEverythingElse ? [BoardItem.everythingElse] : []) + row.apps.map { .app($0.id) }
        }.sorted { key($0) < key($1) }
    }

    private func key(_ item: BoardItem) -> String {
        if case let .app(id) = item { id } else { "" }
    }

    private func isDimmed(_ item: BoardItem) -> Bool {
        guard case let .app(id) = item else { return false }
        return board.apps.first { $0.id == id }?.isPlaying == false
    }

    private func tile(_ item: BoardItem, frame: CGRect, isDimmed: Bool) -> some View {
        let isHeld = drag?.item == item
        let center = isHeld ? drag!.center : CGPoint(x: frame.midX, y: frame.midY)
        return Group {
            switch item {
            case .everythingElse:
                EverythingElseChip(title: chipTitle, isTarget: drag?.target == .everythingElse, isHeld: isHeld)
            case let .app(id):
                AppIcon(id: id).opacity(isDimmed && !isHeld ? 0.5 : 1)
            }
        }
        .overlay {
            if selection == item {
                RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Style.accent, lineWidth: 2)
                    .padding(-3)
            }
        }
        .scaleEffect(isHeld ? 1.08 : pressed == item ? 0.97 : 1)
        .rotationEffect(.degrees(isHeld && !reducesMotion ? drag!.tilt : 0))
        .shadow(color: .black.opacity(isHeld ? 0.5 : 0), radius: isHeld ? 9 : 0, y: isHeld ? 9 : 0)
        .offset(y: hovered == item && drag == nil && pressed == nil && !reducesMotion ? -2 : 0)
        .animation(Style.hover, value: isHeld)
        .animation(Style.hover, value: hovered)
        .animation(Style.hover, value: pressed)
        .animation(.interactiveSpring(response: 0.3, dampingFraction: 0.7), value: drag?.tilt)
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

    private var chipTitle: String { board.hasPlacements ? "Everything else" : "Everything" }

    private var chipMeasure: some View {
        EverythingElseChip(title: chipTitle, isTarget: false, isHeld: false)
            .fixedSize()
            .hidden()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chipWidth = $0 }
            .accessibilityHidden(true)
    }

    private func name(of item: BoardItem) -> String {
        guard case let .app(id) = item else { return chipTitle }
        return board.apps.first { $0.id == id }?.name ?? id
    }

    private func describe(_ item: BoardItem) -> String {
        guard let row = board.rows().first(where: { contains(item, in: $0) }) else { return "" }
        guard case let .app(id) = item else { return "on \(row.speaker.name)" }
        return "on \(row.speaker.name), volume \(Int((board.volume(of: id) * 100).rounded())) percent"
    }

    private func contains(_ item: BoardItem, in row: BoardRow) -> Bool {
        switch item {
        case .everythingElse: row.hasEverythingElse
        case let .app(id): row.apps.contains { $0.id == id }
        }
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
                drag = Drag(item: item,
                            grip: CGSize(width: frame.midX - value.location.x, height: frame.midY - value.location.y),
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

    private func track(_ value: DragGesture.Value, _ layout: BoardLayout) {
        guard var next = drag else { return }
        next.pointer = value.location
        next.tilt = max(-7, min(7, value.velocity.width / 160))
        next.target = target(for: next, layout)
        drag = next
    }

    private func target(for drag: Drag, _ layout: BoardLayout) -> Placement? {
        if drag.item != .everythingElse, let chip = layout.items[.everythingElse], chip.contains(drag.pointer) {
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
        guard let id = layout.row(at: point), let row = board.rows().first(where: { $0.id == id }),
              row.isConnected, row.speaker.hasVolume,
              point.y < (layout.rows.first { $0.id == id }?.frame.minY ?? 0) + BoardLayout.rowHeight
        else { return }
        toggleVolume(.speaker(id))
    }

    // MARK: - Volume

    private func toggleVolume(for item: BoardItem) {
        switch item {
        case let .app(id): toggleVolume(.app(id))
        case .everythingElse:
            guard let row = board.rows().first(where: \.hasEverythingElse), row.speaker.hasVolume else { return }
            toggleVolume(.speaker(row.id))
        }
    }

    private func toggleVolume(_ target: VolumeTarget) {
        if case let .speaker(id) = target { speakerVolume = board.backend?.volume(ofSpeaker: id) ?? 0 }
        volume = volume == target ? nil : target
    }

    private func openRow(in rows: [BoardRow]) -> Speaker.ID? {
        switch volume {
        case let .app(id): rows.first { $0.apps.contains { $0.id == id } }?.id
        case let .speaker(id): rows.first { $0.id == id && $0.isConnected }?.id
        case nil: nil
        }
    }

    @ViewBuilder
    private func volumeDrawer(in row: BoardRow) -> some View {
        if openRow(in: rows) == row.id {
            switch volume {
            case let .app(id):
                VolumeSlider(name: name(of: .app(id)), level: board.volume(of: id)) { board.setVolume($0, of: id) }
            case let .speaker(id):
                VolumeSlider(name: "Speaker volume", level: speakerVolume) {
                    speakerVolume = $0
                    board.backend?.setVolume($0, ofSpeaker: id)
                }
            case nil: EmptyView()
            }
        }
    }

    // MARK: - Permission

    private var permission: some View {
        HStack(spacing: 14) {
            Text("To move sound between speakers, turn on System Audio Recording for Speaker Router.")
                .font(.system(size: 12.5))
                .foregroundStyle(Style.quiet)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(board.permission == .denied ? "Open Settings" : "Turn on") {
                if board.permission == .denied { openPermissionSettings() } else { board.backend?.requestPermission() }
            }
            .buttonStyle(ChipButtonStyle())
        }
        .padding(.horizontal, BoardLayout.sideInset)
        .frame(height: BoardLayout.permissionHeight)
        .overlay(alignment: .top) { Hairline() }
    }

    // MARK: - Keyboard

    /// Left and right choose an icon, up and down move it to another speaker, return opens its volume.
    private func press(_ key: KeyPress) -> KeyPress.Result {
        let rows = board.rows()
        let order = rows.flatMap { row in
            (row.hasEverythingElse ? [BoardItem.everythingElse] : []) + row.apps.map { BoardItem.app($0.id) }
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
