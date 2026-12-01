import LinUICore
import SwiftUI

/// A person's avatar image, or their initials on a stable color while the
/// image loads, fails, or does not exist.
struct AvatarView: View {
    var person: Person
    var size: CGFloat = 28

    var body: some View {
        Group {
            if let url = person.avatarURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        initials
                    }
                }
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(person.displayName)
    }

    private var initials: some View {
        Text(person.initials)
            .font(.system(size: size * 0.36, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(tint))
    }

    private var tint: Color {
        let palette: [Color] = [
            Color(red: 0.36, green: 0.42, blue: 0.82),
            Color(red: 0.30, green: 0.62, blue: 0.55),
            Color(red: 0.78, green: 0.46, blue: 0.32),
            Color(red: 0.55, green: 0.40, blue: 0.78),
            Color(red: 0.24, green: 0.52, blue: 0.78),
            Color(red: 0.72, green: 0.36, blue: 0.50),
        ]
        let total = person.displayName.unicodeScalars.reduce(0) { partial, scalar in
            partial + Int(scalar.value)
        }
        return palette[total % palette.count]
    }
}
