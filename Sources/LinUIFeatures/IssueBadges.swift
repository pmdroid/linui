import Foundation
import LinUICore
import SwiftUI

/// A tinted capsule used for labels and states.
struct ChipView: View {
    var title: String
    var tint: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.22)))
            .foregroundStyle(tint)
            .overlay {
                Capsule().stroke(tint.opacity(0.35), lineWidth: 1)
            }
    }
}

/// A workflow state's colored circle; completed states are filled.
struct StateDot: View {
    var color: String
    var type: String
    var size: CGFloat = 10

    var body: some View {
        let tint = Color(hex: color) ?? .gray
        Group {
            if type == "completed" || type == "canceled" {
                Circle().fill(tint)
            } else if type == "started" {
                Circle()
                    .stroke(tint, lineWidth: 1.5)
                    .overlay(Circle().trim(from: 0, to: 0.5).fill(tint).rotationEffect(.degrees(-90)))
            } else {
                Circle().stroke(tint, lineWidth: 1.5)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Linear's priority glyph: urgent badge, signal bars for high to low, or a dash.
struct PriorityIcon: View {
    var priority: Int

    var body: some View {
        switch priority {
        case 1:
            Image(systemName: "exclamationmark.square.fill")
                .foregroundStyle(Color(red: 0.95, green: 0.45, blue: 0.25))
        case 2 ... 4:
            Image(systemName: "cellularbars", variableValue: Double(5 - priority) / 3)
                .foregroundStyle(.secondary)
        default:
            Image(systemName: "minus")
                .foregroundStyle(.secondary)
        }
    }
}

/// Lays children out left to right and wraps to a new row when full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal _: ProposedViewSize,
        subviews: Subviews,
        cache _: inout ()
    ) {
        var originY = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var originX = bounds.minX
            for index in row.members {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: originX, y: originY), proposal: ProposedViewSize(size))
                originX += size.width + spacing
            }
            originY += row.height + spacing
        }
    }

    private struct Row {
        var members: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.members.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.members.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.members.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.members.append(index)
        }
        if !current.members.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

enum DueDateFormat {
    /// `2026-12-04` → `Dec 4`. Linear due dates are calendar days without a time zone.
    static func display(_ raw: String) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: raw) else {
            return raw
        }
        let display = DateFormatter()
        display.calendar = parser.calendar
        display.locale = parser.locale
        display.timeZone = parser.timeZone
        display.dateFormat = "MMM d"
        return display.string(from: date)
    }
}
