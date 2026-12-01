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
        #expect(mention.projectColor == "#5e6ad2")
        #expect(mention.projectIcon == "🛰️")
        #expect(mention.notificationCategory == "mentions")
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
        #expect(orphan.category == .issue)
        #expect(orphan.projectID == nil)
        #expect(orphan.projectColor == nil)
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
        #expect(fallback.title == "Without __typename the payload decides")

        let outline = InboxOrganizer.outline(for: page.items)
        let atlas = try #require(outline.projects.first)
        #expect(outline.projects.map(\.name) == ["Atlas Sync"])
        #expect(atlas.items.map(\.id) == ["n-issue", "n-project"])
        #expect(atlas.glyph == .emoji("🛰️", colorHex: "#5E6AD2"))
        #expect(try #require(outline.noProject).items.map(\.id) == ["n-noproject", "n-untyped"])
        #expect(try #require(outline.reviews).items.map(\.id) == ["n-pr"])
        #expect(try #require(outline.other).items.map(\.id) == ["n-doc"])
    }

    /// Linear's `category` is the notification reason. A reason that happens to
    /// spell an `InboxCategory` value must not move the row.
    @Test func typenameDecidesTheBucketNotTheCategory() throws {
        let page = try InboxNotificationsDecoder.decode(Data(#"""
        {"data":{"inboxNotifications":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[
          {"__typename":"IssueNotification","id":"a","type":"issueComment","category":"system",
           "createdAt":"2026-11-30T13:00:00Z","issue":{"id":"i","identifier":"ARC-1","title":"T","project":null}},
          {"__typename":"FutureNotification","id":"b","type":"futureThing","category":"mentions",
           "createdAt":"2026-11-30T13:00:00Z","issue":{"id":"j","identifier":"ARC-2","title":"T",
           "project":{"id":"p","name":"P"}}}
        ]}}}
        """#.utf8))
        #expect(!page.hasNextPage)
        #expect(page.endCursor == nil)
        #expect(page.items.map(\.category) == [.issue, .unknown])
        let outline = InboxOrganizer.outline(for: page.items)
        #expect(outline.noProject?.items.map(\.id) == ["a"])
        #expect(outline.other?.items.map(\.id) == ["b"])
        #expect(outline.projects.isEmpty)
    }

    @Test func decodesDocumentInitiativeSystemAndBotRows() throws {
        let page = try InboxNotificationsDecoder.decode(Data(#"""
        {"data":{"inboxNotifications":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[
          {"__typename":"PullRequestNotification","id":"pr","type":"pullRequestReviewRequested",
           "category":"reviews","createdAt":"2026-11-30T16:00:00Z","actor":null,
           "botActor":{"id":"bot-github","name":"GitHub","avatarUrl":"not a url"},"pullRequestId":"pr-1"},
          {"__typename":"DocumentNotification","id":"doc","type":"documentMention","category":"mentions",
           "createdAt":"2026-11-30T15:00:00Z","documentId":"doc-1"},
          {"__typename":"InitiativeNotification","id":"ini","type":"initiativeUpdateCreated",
           "category":"postsAndUpdates","createdAt":"2026-11-30T14:00:00Z",
           "initiative":{"id":"ini-1","name":"Offline first"}},
          {"__typename":"WorkspaceAnnouncementNotification","id":"sys","type":"workspaceAnnouncement",
           "category":"system","createdAt":"2026-11-30T13:00:00Z"}
        ]}}}
        """#.utf8))
        let byID = Dictionary(uniqueKeysWithValues: page.items.map { ($0.id, $0) })
        #expect(byID["pr"]?.category == .pullRequest)
        #expect(byID["pr"]?.actor.displayName == "GitHub")
        #expect(byID["pr"]?.actor.id == "bot-github")
        #expect(byID["pr"]?.actor.avatarURL == nil)
        #expect(byID["doc"]?.category == .document)
        #expect(byID["doc"]?.title == "Document")
        #expect(byID["doc"]?.actor.displayName == "Linear")
        #expect(byID["ini"]?.category == .initiative)
        #expect(byID["ini"]?.title == "Offline first")
        #expect(byID["sys"]?.category == .system)

        let outline = InboxOrganizer.outline(for: page.items)
        #expect(outline.reviews?.items.map(\.id) == ["pr"])
        #expect(outline.other?.items.map(\.id) == ["doc", "ini", "sys"])
    }

    @Test func decodesTheFullMessage() throws {
        let page = try InboxNotificationsDecoder.decode(fixture("inbox-messages.json"))
        #expect(page.items.count == 5)

        let reply = try #require(page.items.first { $0.id == "n-reply" })
        #expect(reply.kind == .reply)
        #expect(reply.eventLabel == "replied")
        #expect(reply.notificationCategory == "commentsAndReplies")
        #expect(reply.message.comment?.body.hasPrefix("Agreed.\n\n- ship `v2`") == true)
        #expect(reply.message.comment?.author?.displayName == "Maya Chen")
        #expect(reply.message.comment?.createdAt?.timeIntervalSince1970 == 1_796_061_600)
        #expect(reply.message.parentComment?.body == "Should we ship **v2** first?")
        #expect(reply.message.parentComment?.author?.displayName == "Pascal M.")
        #expect(reply.snippet == "Agreed. ship v2 ping @leo See ARC-466")
        #expect(reply.url?.absoluteString == "https://linear.app/northwind/issue/ARC-482/sync#comment-c2")
        #expect(reply.actor.avatarURL?.absoluteString == "https://example.com/maya.png")

        let nested = try #require(page.items.first { $0.id == "n-nested-parent" })
        #expect(nested.message.parentComment?.body == "The parent via comment.parent")
        #expect(nested.message.parentComment?.author == nil)
        #expect(nested.url == nil)

        let reaction = try #require(page.items.first { $0.id == "n-reaction" })
        #expect(reaction.kind == .reaction)
        #expect(reaction.message.reactionEmoji == "🎉")
        #expect(reaction.eventLabel == "reacted 🎉 to your comment")
        #expect(reaction.snippet == "Merged the fix.")

        let update = try #require(page.items.first { $0.id == "n-update-comment" })
        #expect(update.category == .project)
        #expect(update.kind == .comment)
        #expect(update.message.comment?.body == "Can we add the invite list?")
        #expect(update.message.projectUpdate?.body == "## On track\n\nBeta opens Dec 9.")
        #expect(update.message.projectUpdate?.author?.displayName == "Sam Okafor")
        #expect(update.snippet == "Can we add the invite list?")
        #expect(update.url?.absoluteString == "https://linear.app/northwind/project/atlas/updates#pu-1")

        let future = try #require(page.items.first { $0.id == "n-future" })
        #expect(future.kind == .unknown)
        #expect(future.eventLabel == "quantum entangled")
        #expect(future.message.isEmpty)
        #expect(future.snippet.isEmpty)
        #expect(future.actor.displayName == "Linear")
    }

    /// Recorded from pmdroid/finear with `LinearInboxClient.inboxQuery`, so it has
    /// the shape Linear's schema returns for that query.
    @Test func decodesAResponseToTheInboxQuery() throws {
        let page = try InboxNotificationsDecoder.decode(fixture("inbox-finear.json"))
        #expect(page.items.map(\.kind) == [.statusChanged, .assigned, .assigned, .mention])
        #expect(page.items.map(\.eventLabel) == [
            "changed the status", "added you to the project", "assigned you", "mentioned you in a comment",
        ])
        #expect(page.items.allSatisfy { $0.url != nil })

        let mention = try #require(page.items.last)
        #expect(mention.notificationCategory == "mentions")
        #expect(mention.message.comment?.author?.displayName == "Human 1")
        #expect(mention.message.parentComment?
            .body == "Please review the GitHub pull request attached to this issue.")
        #expect(mention.message.parentComment?.author?.displayName == "Teammate")
        #expect(mention.snippet == "I'll review https://github.com/acme/linui/pull/128 today.")
        #expect(mention.replyTarget?.parentID == "10000000-0000-4000-8000-000000000131")
        #expect(mention.url?.absoluteString
            .hasSuffix("#comment-10000000-0000-4000-8000-000000000132") == true)
    }

    @Test func anIDOnlyParentMarksAReplyWithoutQuotingIt() throws {
        let payload = Data(#"""
        {"data":{"inboxNotifications":{"pageInfo":{"hasNextPage":false},"nodes":[{
          "id":"n","type":"issueNewComment","createdAt":"2026-11-30T18:00:00Z",
          "comment":{"id":"c2","body":"Yes","parent":{"id":"c1"}},
          "issue":{"id":"i","identifier":"ARC-1","title":"T"}
        }]}}}
        """#.utf8)
        let item = try #require(InboxNotificationsDecoder.decode(payload).items.first)
        #expect(item.message.parentComment == nil)
        #expect(item.commentParentID == "c1")
        #expect(item.kind == .reply)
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
        let response = try IssueDetailDecoder.decodeResponse(fixture("issue.json"))
        let issue = response.detail
        #expect(issue.identifier == "ARC-482")
        #expect(issue.url.absoluteString == "https://linear.app/northwind/issue/ARC-482")
        #expect(issue.descriptionText == "Offline edits collide.\n\n## Expected\n- merged")
        #expect(issue.priority == 1)
        #expect(issue.priorityLabel == "Urgent")
        #expect(issue.dueDate == "2026-12-04")
        #expect(issue.branchName == "pascal/arc-482-sync-conflicts")
        #expect(issue.stateName == "In Progress")
        #expect(issue.stateType == "started")
        #expect(issue.assignee?.displayName == "Pascal M.")
        #expect(issue.labels.map(\.name) == ["Bug", "Sync engine"])
        #expect(issue.projectName == "Atlas Sync")
        #expect(issue.cycle?.displayName == "Cycle 24")
        #expect(issue.cycle?.endsAt != nil)
        #expect(issue.teamKey == "ARC")
        #expect(issue.updatedAt?.timeIntervalSince1970 == 1_796_061_600)
        #expect(issue.comments.count == 4)
        #expect(issue.comments[0].author.displayName == "Priya Raman")
        #expect(issue.comments[0].author.avatarURL?.absoluteString == "https://avatars.example/priya.png")
        #expect(issue.comments[0].createdAt.timeIntervalSince1970 == 1_796_061_600 - (2 * 86400))
        #expect(response.comments == CommentPageInfo(hasNextPage: true, endCursor: "comments-cursor-1"))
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
