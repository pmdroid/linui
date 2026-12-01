import Foundation
@testable import LinUICore
import Testing

struct InboxItemDiagnosisTests {
    @Test func completeIssueRowHasNoMissingData() {
        var row = item(id: "a", projectID: "p1", projectName: "LinUI")
        row.url = URL(string: "https://linear.app/acme/issue/ENG-1")
        let diagnosis = row.diagnosis
        #expect(!diagnosis.hasMissingData)
        #expect(diagnosis.summary.isEmpty)
        #expect(diagnosis.nilFields.contains("readAt"))
        #expect(!diagnosis.nilFields.contains("projectID"))
    }

    @Test func pullRequestPlaceholderTitleAndNoBodyAreMissingData() {
        var row = item(
            id: "pr",
            type: "pullRequestReviewRequested",
            category: .pullRequest,
            pullRequestID: "x"
        )
        row.title = InboxPlaceholder.pullRequestTitle
        row.message = NotificationMessage()
        let diagnosis = row.diagnosis
        #expect(diagnosis.hasMissingData)
        let fields = diagnosis.findings.filter(\.expected).map(\.field)
        #expect(fields == ["title", "snippet"])
        #expect(diagnosis.summary.contains("pullRequestId"))
    }

    @Test func placeholderActorIsMissingData() {
        var row = item(id: "ext", projectID: "p1")
        row.actor = InboxPlaceholder.actor
        row.url = URL(string: "https://linear.app")
        let diagnosis = row.diagnosis
        #expect(diagnosis.hasMissingData)
        #expect(diagnosis.findings.first { $0.field == "actor" }?.problem == .fallback)
    }

    @Test func rawTypeTitleOfASystemRowIsMissingData() {
        var row = item(id: "sys", type: "usageAlert", category: .system)
        row.title = "usageAlert"
        row.message = NotificationMessage()
        let diagnosis = row.diagnosis
        let title = diagnosis.findings.first { $0.field == "title" }
        #expect(title?.problem == .fallback)
        #expect(title?.expected == true)
        // An unknown type's label comes from the fallback, which is listed but not "missing".
        #expect(diagnosis.findings.first { $0.field == "eventLabel" }?.expected == false)
    }
}
