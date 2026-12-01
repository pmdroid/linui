import LinUICore
import SwiftUI

/// The type icon: a small tinted SF Symbol in a circle, used as the avatar badge.
struct NotificationKindIcon: View {
    var kind: NotificationKind
    var size: CGFloat = 16

    var body: some View {
        Image(systemName: kind.symbolName)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(LinUITheme.tint(kind.tint))
            .frame(width: size, height: size)
            .background(Circle().fill(LinUITheme.list))
            .overlay {
                Circle().stroke(LinUITheme.hairline, lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}
