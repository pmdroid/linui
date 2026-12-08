#if os(macOS)
    import LinUICore
    import SwiftUI

    public struct AppTitleBarSwitch: View {
        let current: AppSwitchTarget
        let unread: Int
        let awaitingInput: Int
        let canOpen: (AppSwitchTarget) -> Bool
        let open: (AppSwitchTarget) -> Void

        public init(
            current: AppSwitchTarget,
            unread: Int,
            awaitingInput: Int,
            canOpen: @escaping (AppSwitchTarget) -> Bool,
            open: @escaping (AppSwitchTarget) -> Void
        ) {
            self.current = current
            self.unread = unread
            self.awaitingInput = awaitingInput
            self.canOpen = canOpen
            self.open = open
        }

        public var body: some View {
            HStack(spacing: 12) {
                Text(current.appName)
                    .font(.headline)
                HStack(spacing: 2) {
                    segment(.inbox, count: unread, color: current == .inbox ? .blue : .gray)
                    segment(.agents, count: awaitingInput > 0 ? awaitingInput : nil, color: .orange)
                }
                .padding(2)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }
            .fixedSize()
        }

        private func segment(_ target: AppSwitchTarget, count: Int?, color: Color) -> some View {
            let selected = target == current
            let installed = canOpen(target)
            let button = Button {
                if !selected {
                    open(target)
                }
            } label: {
                HStack(spacing: 5) {
                    if target == .inbox {
                        Image(systemName: "tray")
                            .foregroundStyle(color)
                    } else {
                        RobotIcon()
                            .stroke(color, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                            .frame(width: 14, height: 14)
                            .accessibilityHidden(true)
                    }
                    Text(target.title)
                    if let count {
                        Text(count, format: .number)
                            .monospacedDigit()
                            .foregroundStyle(color)
                    }
                }
                .font(.callout.weight(selected ? .semibold : .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Color.primary.opacity(selected ? 0.1 : 0),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(installed ? 1 : 0.5)
            .disabled(!installed)
            .accessibilityLabel(target.title)
            .accessibilityValue(count.map { String($0) } ?? "")
            .accessibilityAddTraits(selected ? .isSelected : [])
            return HStack { button }
                .help(installed ? target.title : "\(target.appName) is not installed")
        }
    }

    private struct RobotIcon: Shape {
        func path(in rect: CGRect) -> Path {
            let head = CGRect(x: 2, y: 4, width: 10, height: 8)
            var path = Path(roundedRect: head, cornerRadius: 2)
            path.move(to: CGPoint(x: 7, y: 4))
            path.addLine(to: CGPoint(x: 7, y: 1.5))
            path.move(to: CGPoint(x: 5, y: 7.5))
            path.addLine(to: CGPoint(x: 5, y: 8.5))
            path.move(to: CGPoint(x: 9, y: 7.5))
            path.addLine(to: CGPoint(x: 9, y: 8.5))
            return path.applying(CGAffineTransform(scaleX: rect.width / 14, y: rect.height / 14))
        }
    }
#endif
