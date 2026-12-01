import LinUIAgent
import LinUICore
import SwiftUI

/// Agent triage in the main window: the chips on rows and in the detail
/// pane pick an action, writes are confirmed in a dialog, and a reply
/// suggestion opens the row with the draft in its composer.
extension MainWindow {
    /// Nil while the agent is off, which hides every triage control.
    var triageControls: TriageControls? {
        guard let triage, triage.isEnabled else {
            return nil
        }
        return TriageControls(
            coordinator: triage,
            choose: { action, id in chooseTriage(action, for: id) },
            dismiss: { id in triage.dismiss(id) },
            hideSimilar: { id in _ = triage.proposeHidingSimilar(id) }
        )
    }

    private func chooseTriage(_ action: TriageAction, for id: InboxItem.ID) {
        guard let triage else {
            return
        }
        let step = triage.choose(action, for: id, replies: replies) { url in
            openURL(url)
        }
        if case .filledReply = step, itemID != id {
            // Show the composer that now holds the draft.
            itemID = id
        }
    }

    /// The user confirmed the write the dialog showed.
    private func confirmTriage(_ confirmation: TriageConfirmation) {
        if confirmation.removesRow {
            moveSelection(awayFrom: [confirmation.itemID])
        }
        _ = triage?.confirm(confirmation)
    }

    /// The confirmation dialog, the assign notice, the mute rule offer, and
    /// the window's issue store as prompt context.
    func triageChrome(_ content: some View) -> some View {
        ruleOfferChrome(agentChrome(content))
            .confirmationDialog(
                triage?.confirmation?.title ?? "",
                isPresented: confirmationShown,
                titleVisibility: .visible,
                presenting: triage?.confirmation
            ) { (confirmation: TriageConfirmation) in
                Button(confirmation.confirmTitle) {
                    confirmTriage(confirmation)
                }
                Button("Cancel", role: .cancel) {
                    triage?.cancelConfirmation()
                }
            } message: { (confirmation: TriageConfirmation) in
                Text(confirmation.message)
            }
            .overlay(alignment: .top) {
                triageNotice
            }
            .task(id: triage?.notice) {
                await dismissTriageNoticeLater()
            }
            .task {
                let issues = issues
                triage?.windowIssueDetails = { id in issues.cachedDetail(id: id) }
            }
    }

    private var confirmationShown: Binding<Bool> {
        Binding(
            get: { triage?.confirmation != nil },
            set: { (shown: Bool) in
                if !shown {
                    triage?.cancelConfirmation()
                }
            }
        )
    }

    @ViewBuilder
    private var triageNotice: some View {
        if let notice = triage?.notice {
            HStack(spacing: 8) {
                Image(systemName: "sparkle")
                    .foregroundStyle(LinUITheme.accent)
                Text(notice)
                    .font(.callout)
                    .lineLimit(2)
                Button {
                    triage?.dismissNotice()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Dismiss")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(LinUITheme.hairline, lineWidth: 1)
            }
            .shadow(radius: 8, y: 2)
            .padding(.top, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// Hides the assign notice after 6 seconds unless a newer one replaced it.
    private func dismissTriageNoticeLater() async {
        guard let shown: String = triage?.notice else {
            return
        }
        try? await Task.sleep(for: .seconds(6))
        guard triage?.notice == shown else {
            return
        }
        triage?.dismissNotice()
    }
}
