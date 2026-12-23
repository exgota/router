import SwiftUI

enum Style {
    static let panel = Color(red: 0x17 / 255, green: 0x1D / 255, blue: 0x19 / 255)
    static let edge = Color(red: 0x35 / 255, green: 0x3B / 255, blue: 0x37 / 255)
    static let line = Color(red: 0x2F / 255, green: 0x36 / 255, blue: 0x32 / 255)
    static let chip = Color(red: 0x2D / 255, green: 0x34 / 255, blue: 0x30 / 255)
    static let chipHeld = Color(red: 0x3A / 255, green: 0x42 / 255, blue: 0x3D / 255)
    static let text = Color(red: 0xEE / 255, green: 0xEE / 255, blue: 0xEC / 255)
    static let quiet = Color(red: 0xA3 / 255, green: 0xAA / 255, blue: 0xA5 / 255)
    static let accent = Color(red: 0x88 / 255, green: 0x73 / 255, blue: 0xF5 / 255)
    /// Dark enough for white text on it.
    static let accentFill = Color(red: 0x6A / 255, green: 0x55 / 255, blue: 0xDC / 255)
    static let accentText = Color(red: 0xB9 / 255, green: 0xAD / 255, blue: 0xFF / 255)
    static let target = Color(red: 0x27 / 255, green: 0x26 / 255, blue: 0x43 / 255)

    static let corner: CGFloat = 16
    /// Icons making room, and an icon landing where it was dropped.
    static let settle = Animation.spring(duration: 0.28, bounce: 0.14)
    /// The panel comes in fast and slows down, and leaves even faster.
    static let appear = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
    static let disappear = Animation.easeOut(duration: 0.13)
    static let hover = Animation.easeOut(duration: 0.12)
}
