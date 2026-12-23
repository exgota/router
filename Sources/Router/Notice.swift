import RouterCore
import SwiftUI

/// The strip under the rows: one thing to do, in one line, with a quieter line that says why.
struct Notice: Equatable {
    struct Choice: Equatable {
        let title: String
        var isMain = false
        let action: Action
    }

    enum Action: Equatable {
        case moveToApplications, askPermission, openPermissionSettings, connectChrome, skip, openAtLogin, restart
    }

    let title: String
    var detail = ""
    var choices: [Choice] = []

    /// Text on the first line of the grid, and choices on a line of their own.
    var height: CGFloat { 2 * BoardLayout.rowPadding + BoardLayout.lineHeight * (choices.isEmpty ? 1 : 2) }
}

extension Notice {
    static let misplaced = Notice(title: "Move Router to Applications.", detail: "From the disk image it can't update itself.",
                                  choices: [.init(title: "Move", isMain: true, action: .moveToApplications)])

    static let noSpeaker = Notice(title: "No speaker is connected.", detail: "Connect one and it shows up here.")

    static func update(_ version: String) -> Notice {
        Notice(title: "Version \(version) is ready.", detail: "Takes a second. Every app stays on its speaker.",
               choices: [.init(title: "Restart", isMain: true, action: .restart)])
    }

    static func permission(_ permission: CapturePermission) -> Notice? {
        switch permission {
        case .granted: nil
        case .undetermined:
            Notice(title: "Allow System Audio Recording.", detail: "Without it, Router can't move or boost any sound.",
                   choices: [.init(title: "Ask me", isMain: true, action: .askPermission)])
        case .denied: guide(.denied)
        }
    }

    static func guide(_ guide: FirstRun.Guide, opensAtLogin: Bool = false) -> Notice {
        switch guide {
        case .oneSpeaker:
            Notice(title: "Only one speaker is connected.", detail: "Connect another one and it shows up here.")
        case .tune:
            Notice(title: "Drag the tune to another speaker.", detail: "It starts playing when you pick it up.")
        case .playSomething:
            Notice(title: "Now the same with a real app.", detail: "Play something, and its icon shows up here.")
        case .app:
            Notice(title: "Drag an app to another speaker.", detail: "The first time, macOS asks for your OK.")
        case .permission:
            Notice(title: "Press Allow.", detail: "Then it goes through. Nothing is recorded.")
        case .denied:
            Notice(title: "macOS is blocking Router.", detail: "Turn it on in Settings and it goes through.",
                   choices: [.init(title: "Open Settings", isMain: true, action: .openPermissionSettings)])
        case .chrome:
            Notice(title: "Chrome can go tab by tab.", detail: "Connect it, and drag each tab to its own speaker.",
                   choices: [.init(title: "Connect Chrome", isMain: true, action: .connectChrome), .init(title: "Not now", action: .skip)])
        case .playTab:
            Notice(title: "Chrome is connected.", detail: "Play something in a tab, and it shows up here.",
                   choices: [.init(title: "Later", action: .skip)])
        case .tab:
            Notice(title: "Drag a tab to another speaker.", detail: "The rest of Chrome stays where it is.")
        case .microphone:
            Notice(title: "macOS asks about the microphone.", detail: "This speaker has one. Either answer is fine.")
        case .farewell:
            Notice(title: "That's it.", detail: "Click a speaker for its volume.",
                   choices: opensAtLogin ? [] : [.init(title: "Open at login", action: .openAtLogin)])
        }
    }
}

struct NoticeStrip: View {
    let notice: Notice
    let isFirst: Bool
    let act: (Notice.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Style.text)
                Text(notice.detail).font(.system(size: 11.5)).foregroundStyle(Style.quiet)
            }
            .lineLimit(1)
            .frame(height: BoardLayout.lineHeight)
            if !notice.choices.isEmpty {
                HStack(spacing: BoardLayout.gap) {
                    ForEach(notice.choices, id: \.title) { choice in
                        Button(choice.title) { act(choice.action) }.buttonStyle(ChipButtonStyle(isMain: choice.isMain))
                    }
                }
                .frame(height: BoardLayout.lineHeight, alignment: .bottom)
            }
        }
        .id(notice.title)
        .transition(.opacity)
        .padding(.vertical, BoardLayout.rowPadding)
        .padding(.leading, BoardLayout.nameInset)
        .padding(.trailing, BoardLayout.sideInset)
        .frame(width: BoardLayout.width, height: notice.height, alignment: .topLeading)
        .overlay(alignment: .top) { if !isFirst { Hairline() } }
        .accessibilityElement(children: .contain)
    }
}

/// Shows the drag once in a while until someone does it: a copy of the icon glides to another speaker.
struct DragHint: View {
    private struct Pose {
        var progress = 0.0
        var opacity = 0.0
        var scale = 1.0
    }

    let item: BoardItem
    let from: CGPoint
    let to: CGPoint

    var body: some View {
        KeyframeAnimator(initialValue: Pose(), repeating: true) { pose in
            icon
                .scaleEffect(pose.scale)
                .shadow(color: .black.opacity(0.5), radius: 7, y: 6)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "cursorarrow").font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.black, .white).shadow(color: .black.opacity(0.6), radius: 1.5, y: 1)
                        .offset(x: 3, y: 7)
                }
                .opacity(pose.opacity)
                .position(x: from.x + (to.x - from.x) * pose.progress, y: from.y + (to.y - from.y) * pose.progress)
        } keyframes: { _ in
            KeyframeTrack(\.opacity) {
                LinearKeyframe(0, duration: 1.1)
                LinearKeyframe(0.85, duration: 0.2)
                LinearKeyframe(0.85, duration: 1.35)
                LinearKeyframe(0, duration: 0.3)
                LinearKeyframe(0, duration: 1.4)
            }
            KeyframeTrack(\.scale) {
                LinearKeyframe(1, duration: 1.2)
                CubicKeyframe(1.12, duration: 0.25)
                LinearKeyframe(1.12, duration: 0.9)
                CubicKeyframe(1, duration: 0.2)
            }
            KeyframeTrack(\.progress) {
                LinearKeyframe(0, duration: 1.45)
                CubicKeyframe(1, duration: 0.85)
                LinearKeyframe(1, duration: 0.7)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var icon: some View {
        if case let .app(id) = item { AppIcon(id: id) }
    }
}
