import AppKit
import RouterCore
import SwiftUI

struct Hairline: View {
    var body: some View {
        Style.line.frame(height: 1).padding(.horizontal, BoardLayout.sideInset)
    }
}

/// The left side of a row, with room for its icons and the volume drawer below. The icons are drawn over it.
struct SpeakerRow<Drawer: View>: View {
    let row: BoardRow
    let iconLines: Int
    let isTarget: Bool
    let isFirst: Bool
    @ViewBuilder let drawer: Drawer

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: BoardLayout.symbolGap) {
                Image(systemName: row.speaker.symbol)
                    .font(.system(size: 13.5))
                    .foregroundStyle(isTarget ? Style.accentText : Style.quiet)
                    .frame(width: BoardLayout.symbolWidth)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.speaker.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Style.text)
                        .lineLimit(row.isConnected ? 2 : 1)
                    if !row.isConnected {
                        Text("Not connected").font(.system(size: 11)).foregroundStyle(Style.quiet)
                    }
                }
                .frame(width: BoardLayout.nameWidth, alignment: .leading)
                Spacer(minLength: 0)
            }
            .opacity(row.isConnected ? 1 : 0.5)
            .padding(.horizontal, BoardLayout.sideInset)
            .frame(height: BoardLayout.lineHeight)
            .padding(.bottom, CGFloat(iconLines - 1) * BoardLayout.lineHeight)
            drawer
        }
        .padding(.vertical, BoardLayout.rowPadding)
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
            .padding(.horizontal, 8)
            .frame(height: BoardLayout.chipHeight)
            .background(isTarget ? Style.accent.opacity(0.55) : isHeld ? Style.chipHeld : Style.chip,
                        in: .rect(cornerRadius: 7, style: .continuous))
    }
}

struct AppIcon: View {
    let id: BoardApp.ID

    var body: some View {
        if id == BoardApp.tune {
            // As big as the picture inside a Mac app's icon.
            Image(systemName: "music.note")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Style.accentFill, in: .rect(cornerRadius: 6.5, style: .continuous))
                .frame(width: BoardLayout.iconSize, height: BoardLayout.iconSize)
        } else {
            Image(nsImage: Self.image(for: id))
                .resizable()
                .interpolation(.high)
                .frame(width: BoardLayout.iconSize, height: BoardLayout.iconSize)
        }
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

/// The site's own icon, as Chrome shows it on a tab, or a globe for a site without one. On a speaker's
/// row it also says which browser it is from.
struct TabIcon: View {
    let tab: BrowserTab?
    let showsBrowser: Bool

    var body: some View {
        Group {
            if let tab, let icon = Self.icon(for: tab) {
                Image(nsImage: icon.image)
                    .renderingMode(icon.isBlack ? .template : .original)
                    .resizable().interpolation(.high).scaledToFit()
                    .foregroundStyle(Style.text)
            } else {
                Image(systemName: "globe").resizable().fontWeight(.light).scaledToFit().foregroundStyle(Style.quiet)
            }
        }
        // As big as the apps around it on a speaker's row, and as the symbols above it in a list of tabs.
        .frame(width: showsBrowser ? 26 : 20, height: showsBrowser ? 26 : 20)
        .clipShape(.rect(cornerRadius: showsBrowser ? 6 : 4.5, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if let tab, showsBrowser { badge(tab.browser).offset(x: 5, y: 5).transition(.opacity) }
        }
        .animation(Style.hover, value: showsBrowser)
        .frame(width: BoardLayout.iconSize, height: BoardLayout.iconSize)
    }

    /// Only the round part of Chrome's icon, without the white square around it.
    private func badge(_ browser: BoardApp.ID) -> some View {
        AppIcon(id: browser)
            .scaleEffect(12 / (BoardLayout.iconSize * 0.6))
            .frame(width: 12, height: 12)
            .clipShape(.circle)
            .padding(1.5)
            .background(Style.panel, in: .circle)
    }

    private final class Icon {
        let image: NSImage
        /// A black icon would disappear on the dark panel, so it is drawn light, as in a dark Chrome.
        let isBlack: Bool

        init?(_ data: Data) {
            guard let image = NSImage(data: data) else { return nil }
            self.image = image
            isBlack = Self.isBlack(image)
        }

        private static func isBlack(_ image: NSImage) -> Bool {
            let side = 16
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            let solid = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0 + 3] > 200 }
            // A full square is a picture with its own background; only a loose shape is redrawn.
            guard !solid.isEmpty, solid.count < side * side * 9 / 10 else { return false }
            return solid.allSatisfy { max(pixels[$0], pixels[$0 + 1], pixels[$0 + 2]) < 90 }
        }
    }

    @MainActor private static let icons = NSCache<NSData, Icon>()

    @MainActor private static func icon(for tab: BrowserTab) -> Icon? {
        guard let data = tab.icon as NSData? else { return nil }
        if let icon = icons.object(forKey: data) { return icon }
        guard let icon = Icon(data as Data) else { return nil }
        icons.setObject(icon, forKey: data)
        return icon
    }
}

/// How many tabs are waiting inside a browser.
struct TabCount: View {
    let count: Int

    var body: some View {
        if count > 1 {
            Text("\(count)")
                .font(.system(size: 9.5, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Style.panel)
                .padding(.horizontal, 4)
                .frame(minWidth: 14, minHeight: 14)
                .background(Style.text, in: .capsule)
                .overlay { Capsule().inset(by: -1.5).stroke(Style.panel, lineWidth: 1.5) }
                .offset(x: 1, y: 1)
                .accessibilityHidden(true)
        }
    }
}

/// One tab in an open browser. Its icon is drawn over it, like every icon.
struct TabLine: View {
    let title: String
    let isStuck: Bool
    let isHeld: Bool
    let isHovered: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(Style.text.opacity(0.86)).lineLimit(1).accessibilityHidden(true)
            Spacer(minLength: 0)
            if isStuck { Text("Can't be moved").foregroundStyle(Style.quiet).fixedSize() }
        }
        .font(.system(size: 12.5))
        .opacity(isHeld ? 0.3 : 1)
        .padding(.leading, BoardLayout.nameInset - 6)
        .padding(.trailing, BoardLayout.sideInset - 6)
        .frame(width: BoardLayout.width - 12, height: BoardLayout.lineHeight)
        .background(isHovered ? Style.chip.opacity(0.6) : .clear, in: .rect(cornerRadius: 8, style: .continuous))
        .animation(Style.hover, value: isHovered)
    }
}

struct BrowserSetupLine: View {
    let name: String
    let setUp: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("Send each tab to its own speaker.").font(.system(size: 12)).foregroundStyle(Style.quiet)
            Spacer(minLength: 0)
            Button("Set up", action: setUp).buttonStyle(ChipButtonStyle()).accessibilityLabel("Set up tabs for \(name)")
        }
        .padding(.leading, BoardLayout.nameInset)
        .padding(.trailing, BoardLayout.sideInset)
        .frame(height: BoardLayout.lineHeight)
    }
}

/// 100 is the sound as it is. For apps and tabs that is the middle, and the right half boosts.
struct VolumeSlider: View {
    let name: String
    let level: Float
    var loudest: Float = 1
    let set: (Float) -> Void
    private var percent: Int { Int((level * 100).rounded()) }
    private var isBoosted: Bool { level > 1 }
    private let knob: CGFloat = 14

    var body: some View {
        HStack(spacing: BoardLayout.gap) {
            Text(name).foregroundStyle(Style.text).lineLimit(1).frame(width: 90, alignment: .leading).accessibilityHidden(true)
            GeometryReader { track in
                let travel = track.size.width - knob
                let filled = travel * CGFloat(level / loudest), normal = travel * CGFloat(1 / loudest)
                ZStack(alignment: .leading) {
                    Capsule().fill(Style.chipHeld).frame(height: 4)
                    Capsule().fill(Style.accent).frame(width: knob / 2 + filled, height: 4)
                    if loudest > 1 {
                        if isBoosted {
                            Rectangle().fill(Style.accentText).frame(width: filled - normal, height: 4).offset(x: knob / 2 + normal)
                        }
                        Capsule().fill(isBoosted ? Style.accentText : Style.quiet).frame(width: 2, height: 10)
                            .offset(x: knob / 2 + normal - 1)
                    }
                    Circle().fill(Color(white: 0.95)).frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        .offset(x: filled)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    set(loudest * Float(max(0, min(1, (value.location.x - knob / 2) / travel))))
                })
                .accessibilityElement()
                .accessibilityLabel("\(name) volume")
                .accessibilityValue("\(percent) percent")
                .accessibilityAdjustableAction { set(level + ($0 == .increment ? 0.05 : -0.05)) }
            }
            Text("\(percent)").monospacedDigit().foregroundStyle(isBoosted ? Style.accentText : Style.quiet)
                .frame(width: 24, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .font(.system(size: 12))
        .padding(.leading, BoardLayout.nameInset)
        .padding(.trailing, BoardLayout.sideInset)
        .frame(height: BoardLayout.lineHeight)
        // A trackpad ticks when the knob catches at 100.
        .onChange(of: level) {
            if loudest > 1, level == 1 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
    }
}

struct ChipButtonStyle: ButtonStyle {
    var isMain = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .foregroundStyle(Style.text)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(isMain ? Style.accentFill.opacity(configuration.isPressed ? 0.8 : 1)
                        : configuration.isPressed ? Style.chipHeld : Style.chip, in: .rect(cornerRadius: 7, style: .continuous))
            .fixedSize()
    }
}
