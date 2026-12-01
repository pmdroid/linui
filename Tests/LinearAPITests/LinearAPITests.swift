import Foundation
@testable import LinearAPI
import LinUICore
import Testing

struct InboxNotificationsDecoderTests {
    @Test func decodesTheInboxEnvelopeIntoBuckets() throws {
        let page = try InboxNotificationsDecoder.decode(fixture("inbox.json"))
        #expect(page.hasNextPage)
        #expect(page.endCursor == "cursor-1")
        #expect(page.items.count == 6)

        let mention = try #require(page.items.first { $0.id == "n-issue" })
        #expect(mention.category == .issue)
        #expect(mention.isUnread)
        #expect(mention.issueIdentifier == "ARC-482")
        #expect(mention.projectName == "Atlas Sync")
        #expect(mention.snippet == "Can you sanity-check the merge?")
        #expect(mention.actor.avatarURL == nil)
        #expect(mention.createdAt.timeIntervalSince1970 == 1_796_061_600)
        #expect(mention.snoozedUntilAt != nil)
        #expect(mention.eventLabel == "mentioned you")
        #expect(mention.commentID == "c1")
        #expect(mention.commentParentID == "c0")
        // A reply to a reply nests under the thread's top-level comment.
        #expect(mention.replyTarget == ReplyTarget(issueID: "issue-1", parentID: "c0"))

        let orphan = try #require(page.items.first { $0.id == "n-noproject" })
        #expect(orphan.projectID == nil)
        #expect(!orphan.isUnread)
        #expect(orphan.readAt?.timeIntervalSince1970 == 1_796_058_000)
        #expect(orphan.actor.avatarURL == nil)
        #expect(orphan.replyTarget == nil)

        let pullRequest = try #require(page.items.first { $0.id == "n-pr" })
        #expect(pullRequest.category == .pullRequest)
        #expect(pullRequest.pullRequestID == "pr-1287")
        #expect(pullRequest.title == "Pull request")
        #expect(pullRequest.actor.avatarURL == nil)

        let update = try #require(page.items.first { $0.id == "n-project" })
        #expect(update.category == .project)
        #expect(update.title == "Vector clocks land this week.")
        #expect(update.projectID == "p-atlas")

        let document = try #require(page.items.first { $0.id == "n-doc" })
        #expect(document.category == .document)
        #expect(document.actor.displayName == "Linear")
        #expect(document.snippet == "Spec note")

        let fallback = try #require(page.items.first { $0.id == "n-untyped" })
        #expect(fallback.category == .issue)
        #expect(fallback.title == "Category falls back to the issue")

        let outline = InboxOrganizer.outline(for: page.items)
        let projectIDs = try #require(outline.projects.first).items.map(\.id)
        #expect(outline.projects.map(\.name) == ["Atlas Sync"])
        #expect(projectIDs.contains("n-issue"))
        #expect(try #require(outline.noProject).items.map(\.id) == ["n-noproject", "n-untyped"])
        #expect(try #require(outline.reviews).items.map(\.id) == ["n-pr"])
        #expect(try #require(outline.other).items.map(\.id) == ["n-doc"])
    }

    @Test func graphQLErrorBecomesADecodingError() {
        let payload = Data(#"{"errors":[{"message":"Authentication required"}]}"#.utf8)
        #expect(throws: LinearDecodingError(message: "Authentication required")) {
            try InboxNotificationsDecoder.decode(payload)
        }
    }

    @Test func malformedJSONFails() {
        #expect(throws: LinearDecodingError.self) {
            try InboxNotificationsDecoder.decode(Data("{".utf8))
        }
    }
}

struct IssueDetailDecoderTests {
    @Test func decodesIssueDetailCommentsAndLabels() throws {
        let issue = try IssueDetailDecoder.decode(fixture("issue.json"))
        #expect(issue.identifier == "ARC-482")
        #expect(issue.url.absoluteString == "https://linear.app/northwind/issue/ARC-482")
        #expect(issue.descriptionText == "Offline edits collide.")
        #expect(issue.priorityLabel == "Urgent")
        #expect(issue.dueDate == "2026-12-04")
        #expect(issue.stateName == "In Progress")
        #expect(issue.stateType == "started")
        #expect(issue.assignee?.displayName == "Pascal M.")
        #expect(issue.labels.map(\.name) == ["Bug", "Sync engine"])
        #expect(issue.projectName == "Atlas Sync")
        #expect(issue.teamKey == "ARC")
        #expect(issue.comments.count == 2)
        #expect(issue.comments[1].parentID == "c-parent")
        #expect(issue.comments[0].author.displayName == "Priya Raman")
        #expect(issue.comments[0].createdAt.timeIntervalSince1970 == 1_796_061_600 - (2 * 86400))
    }

    @Test func nullIssueThrows() {
        let payload = Data(#"{"data":{"issue":null}}"#.utf8)
        #expect(throws: LinearDecodingError(message: "Response did not include an issue.")) {
            try IssueDetailDecoder.decode(payload)
        }
    }

    @Test func invalidIssueURLThrows() {
        let payload = Data(
            #"{"data":{"issue":{"id":"i","identifier":"ARC-1","title":"T","url":""}}}"#.utf8
        )
        #expect(throws: LinearDecodingError(message: "Issue URL was not valid.")) {
            try IssueDetailDecoder.decode(payload)
        }
    }
}

struct OAuthTests {
    @Test func pkceMatchesTheRFC7636Vector() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let challenge = PKCE.challenge(for: verifier)
        #expect(challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func generatedVerifierIsURLSafeAndMatchesItsChallenge() {
        let pkce = PKCE.generate()
        #expect((43 ... 128).contains(pkce.verifier.count))
        #expect(pkce.verifier.allSatisfy { character in
            character.isLetter || character.isNumber || character == "-" || character == "_"
        })
        #expect(pkce.challenge == PKCE.challenge(for: pkce.verifier))
        #expect(!pkce.challenge.contains("="))
        #expect(!pkce.challenge.contains("+"))
        #expect(!pkce.challenge.contains("/"))
    }

    @Test func placeholderConfigMatchesTheExampleFile() throws {
        let file = repositoryRoot().appendingPathComponent("Config/oauth.example.json")
        let loaded = try OAuthClientConfig.load(from: Data(contentsOf: file))
        #expect(loaded == OAuthClientConfig.placeholder)
        #expect(loaded.isPlaceholder)
        try loaded.validate()
    }

    @Test func customSchemeRedirectIsRejected() {
        var config = OAuthClientConfig.placeholder
        config.linearRedirectURI = "com.pmdroid.linui://oauth/callback"
        #expect(throws: OAuthConfigError.redirectMustBeHTTPOrHTTPS(config.linearRedirectURI)) {
            try config.validate()
        }
    }

    @Test func emptyClientIDIsRejected() {
        var config = OAuthClientConfig.placeholder
        config.linearClientID = ""
        #expect(throws: OAuthConfigError.emptyClientID) {
            try config.validate()
        }
    }

    @Test func missingWriteScopeIsRejected() {
        var config = OAuthClientConfig.placeholder
        config.scopes = ["read"]
        #expect(throws: OAuthConfigError.missingReadWriteScope) {
            try config.validate()
        }
    }

    @Test func authorizeURLCarriesPKCEAndNoSecret() throws {
        let request = OAuthAuthorizeRequest(
            config: .placeholder,
            state: "state-1",
            codeChallenge: "challenge-1"
        )
        let url = try #require(request.url())
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })

        #expect(url.host == "linear.app")
        #expect(values["client_id"] == "YOUR_LINEAR_CLIENT_ID")
        #expect(values["redirect_uri"] == "http://localhost:8787/oauth/callback")
        #expect(values["response_type"] == "code")
        #expect(values["scope"] == "read,write")
        #expect(values["state"] == "state-1")
        #expect(values["code_challenge"] == "challenge-1")
        #expect(values["code_challenge_method"] == "S256")
        #expect(values["actor"] == "user")
        #expect(values["client_secret"] == nil)
        #expect(values["code_verifier"] == nil)
        #expect(LinearEndpoint.token.host == "api.linear.app")
        #expect(LinearEndpoint.graphql.path == "/graphql")
        #expect(LinearEndpoint.revoke.path == "/oauth/revoke")
    }
}

func fixture(_ name: String, file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
        .appendingPathComponent(name)
    return try Data(contentsOf: url)
}

private func repositoryRoot(file: String = #filePath) -> URL {
    URL(fileURLWithPath: file)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}
