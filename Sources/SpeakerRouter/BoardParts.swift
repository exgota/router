import AppKit
import SpeakerRouterCore
import SwiftUI

struct Hairline: View {
    var body: some View {
        Style.line.frame(height: 1).padding(.horizontal, BoardLayout.sideInset)
    }
}

/// The left side of a row, with room for the volume drawer below. The icons are drawn over it.
struct SpeakerRow<Drawer: View>: View {
    let row: BoardRow
    let isTarget: Bool
    let isFirst: Bool
    @ViewBuilder let drawer: Drawer

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: row.speaker.symbol)
                    .font(.system(size: 13.5))
                    .foregroundStyle(isTarget ? Style.accentText : Style.quiet)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.speaker.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Style.text)
                        .lineLimit(row.isConnected ? 2 : 1)
                    if !row.isConnected {
                        Text("Not connected").font(.system(size: 11)).foregroundStyle(Style.quiet)
                    }
                }
                .frame(width: BoardLayout.speakerWidth - 27, alignment: .leading)
                Spacer(minLength: 0)
            }
            .opacity(row.isConnected ? 1 : 0.5)
            .padding(.horizontal, BoardLayout.sideInset)
            .frame(height: BoardLayout.rowHeight)
            drawer
        }
        .frame(width: BoardLayout.width)
        .background(isTarget ? Style.target : .clear)
        .overlay(alignment: .top) { if !isFirst { Hairline() } }
        .animation(Style.hover, value: isTarget)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.speaker.name)
    }
}

struct EverythingElseChip: View {
    static let title = "Everything else"
    let isTarget: Bool
    let isHeld: Bool

    var body: some View {
        Text(Self.title)
            .font(.system(size: 12))
            .foregroundStyle(isTarget ? Style.text : Style.text.opacity(0.86))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: BoardLayout.chipHeight)
            .background(isTarget ? Style.accent.opacity(0.55) : isHeld ? Style.chipHeld : Style.chip,
                        in: .rect(cornerRadius: 7, style: .continuous))
    }
}

struct AppIcon: View {
    let id: BoardApp.ID

    var body: some View {
        Image(nsImage: Self.image(for: id))
            .resizable()
            .interpolation(.high)
            .frame(width: BoardLayout.iconSize, height: BoardLayout.iconSize)
    }

    @MainActor private static var images: [BoardApp.ID: NSImage] = [:]

    @MainActor private static func image(for id: BoardApp.ID) -> NSImage {
        if let image = images[id] { return image }
        let workspace = NSWorkspace.shared
        let image = if id.hasPrefix("exe:") {
            workspace.icon(forFile: String(id.dropFirst("exe:".count)))
        } else if let url = workspace.urlForApplication(withBundleIdentifier: id) {
            workspace.icon(forFile: url.path)
        } else {
            workspace.icon(for: .applicationBundle)
        }
        images[id] = image
        return image
    }
}

struct VolumeSlider: View {
    let name: String
    let level: Float
    let set: (Float) -> Void
    private var percent: Int { Int((level * 100).rounded()) }
    private let knob: CGFloat = 14

    var body: some View {
        HStack(spacing: 10) {
            Text(name).foregroundStyle(Style.text).lineLimit(1).frame(width: 96, alignment: .leading).accessibilityHidden(true)
            GeometryReader { track in
                let travel = track.size.width - knob
                ZStack(alignment: .leading) {
                    Capsule().fill(Style.chipHeld).frame(height: 4)
                    Capsule().fill(Style.accent).frame(width: knob / 2 + travel * CGFloat(level), height: 4)
                    Circle().fill(Color(white: 0.95)).frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        .offset(x: travel * CGFloat(level))
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    set(Float(max(0, min(1, (value.location.x - knob / 2) / travel))))
                })
                .accessibilityElement()
                .accessibilityLabel("\(name) volume")
                .accessibilityValue("\(percent) percent")
                .accessibilityAdjustableAction { set(level + ($0 == .increment ? 0.05 : -0.05)) }
            }
            Text("\(percent)").monospacedDigit().foregroundStyle(Style.quiet)
                .frame(width: 24, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .font(.system(size: 12))
        .padding(.horizontal, BoardLayout.sideInset)
        .padding(.bottom, 12)
        .frame(height: BoardLayout.volumeHeight)
    }
}

struct ChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .foregroundStyle(Style.text)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(configuration.isPressed ? Style.chipHeld : Style.chip, in: .rect(cornerRadius: 7, style: .continuous))
            .fixedSize()
    }
}
