import LinUICore
import SwiftUI

enum LinUITheme {
    static let window = Color(red: 0.086, green: 0.090, blue: 0.102)
    static let sidebar = Color(red: 0.067, green: 0.071, blue: 0.082)
    static let list = Color(red: 0.094, green: 0.098, blue: 0.114)
    static let detail = Color(red: 0.102, green: 0.106, blue: 0.122)
    static let selection = Color(red: 0.165, green: 0.188, blue: 0.345)
    static let accent = Color(red: 0.369, green: 0.416, blue: 0.824)
    static let unread = Color(red: 0.353, green: 0.541, blue: 0.980)
    static let hairline = Color.white.opacity(0.08)
    static let card = Color.white.opacity(0.05)
    static let link = Color(red: 0.55, green: 0.62, blue: 1.0)
    static let mention = Color(red: 0.62, green: 0.67, blue: 1.0)
    static let mentionBackground = Color(red: 0.369, green: 0.416, blue: 0.824).opacity(0.24)
    static let codeBackground = Color.white.opacity(0.08)
    static let quoteBar = Color.white.opacity(0.18)

    static func tint(_ tint: NotificationTint) -> Color {
        switch tint {
        case .blue: Color(red: 0.42, green: 0.56, blue: 0.98)
        case .gray: Color(red: 0.62, green: 0.64, blue: 0.70)
        case .yellow: Color(red: 0.95, green: 0.79, blue: 0.30)
        case .purple: Color(red: 0.66, green: 0.52, blue: 0.95)
        case .green: Color(red: 0.30, green: 0.72, blue: 0.51)
        case .red: Color(red: 0.92, green: 0.40, blue: 0.40)
        case .orange: Color(red: 0.95, green: 0.60, blue: 0.29)
        }
    }
}

extension Color {
    init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            value.removeFirst()
        }
        guard value.count == 6, let number = UInt32(value, radix: 16) else {
            return nil
        }
        let red = Double((number >> 16) & 0xFF) / 255
        let green = Double((number >> 8) & 0xFF) / 255
        let blue = Double(number & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }
}
