import LinUICore
import SwiftUI

/// "Hide these from now on?": the mute rule `MuteRuleSuggester` offers after
/// repeated archives or ignores, or after Hide similar… on an Ignore
/// suggestion. Only the Hide button adds the rule; No Thanks changes nothing.
extension MainWindow {
    func ruleOfferChrome(_ content: some View) -> some View {
        content.overlay(alignment: .bottomTrailing) {
            if let offer = ruleSuggestions?.offer {
                MuteRuleOfferCard(
                    offer: offer,
                    matchingCount: matchingVisibleIDs(offer).count,
                    accept: { acceptRuleOffer(offer) },
                    decline: { ruleSuggestions?.decline(offer) }
                )
                .padding(16)
                .padding(.bottom, controller.undoableArchive == nil ? 0 : 56)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: ruleSuggestions?.offer?.id)
    }

    /// Rows on screen now that the offered rule would move to Muted.
    private func matchingVisibleIDs(_ offer: MuteRuleOffer) -> Set<InboxItem.ID> {
        let conditions = offer.pattern.conditions
        return Set(controller.visibleItems.filter { conditions.matches(InboxRuleSubject(item: $0)) }
            .map(\.id))
    }

    private func acceptRuleOffer(_ offer: MuteRuleOffer) {
        moveSelection(awayFrom: matchingVisibleIDs(offer))
        _ = ruleSuggestions?.accept(offer)
    }
}

/// The offer as a card: why, what the rule hides, and the two answers.
struct MuteRuleOfferCard: View {
    var offer: MuteRuleOffer
    /// Rows in the inbox now that the rule would hide.
    var matchingCount: Int
    var accept: () -> Void
    var decline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bell.slash")
                    .foregroundStyle(LinUITheme.accent)
                Text(offer.title)
                    .fontWeight(.semibold)
            }
            Text(offer.message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LabeledContent("Rule") {
                Text(offer.pattern.title)
            }
            .font(.caption)
            if matchingCount > 0 {
                Text(
                    "\(matchingCount) notification\(matchingCount == 1 ? "" : "s") in your inbox would move to Muted."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("No Thanks", action: decline)
                    .help("Keep the rules as they are. LinUI won’t offer this rule again.")
                Button("Hide from Now On", action: accept)
                    .buttonStyle(.borderedProminent)
                    .help("Add this mute rule. Settings › Filters can turn it off.")
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(maxWidth: 380, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LinUITheme.card))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(LinUITheme.accent.opacity(0.45), lineWidth: 1)
        }
        .shadow(radius: 10, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(offer.title)
    }
}
