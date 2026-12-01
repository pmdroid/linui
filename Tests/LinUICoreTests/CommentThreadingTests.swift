import Foundation
import LinUICore
import Testing

struct CommentThreadingTests {
    @Test func groupsRepliesUnderTheirTopLevelCommentOldestFirst() {
        let comments = [
            comment("reply-2", minute: 30, parent: "root-a"),
            comment("root-b", minute: 20),
            comment("root-a", minute: 10),
            comment("reply-1", minute: 15, parent: "root-a"),
        ]
        let threads = CommentThreading.threads(comments)
        #expect(threads.map(\.id) == ["root-a", "root-b"])
        #expect(threads[0].comments.map(\.id) == ["root-a", "reply-1", "reply-2"])
        #expect(threads[1].comments.map(\.id) == ["root-b"])
    }

    @Test func aReplyToAReplyJoinsTheTopLevelThread() {
        let comments = [
            comment("root", minute: 1),
            comment("reply", minute: 2, parent: "root"),
            comment("nested", minute: 3, parent: "reply"),
        ]
        #expect(CommentThreading.threads(comments).map(\.id) == ["root"])
        #expect(CommentThreading.rootID(of: "nested", in: comments) == "root")
        #expect(CommentThreading.rootID(of: "root", in: comments) == "root")
    }

    @Test func aReplyWhoseParentIsNotLoadedIsKeyedByThatParent() {
        let comments = [comment("reply", minute: 5, parent: "missing-root")]
        let threads = CommentThreading.threads(comments)
        #expect(threads.map(\.id) == ["missing-root"])
        #expect(threads[0].comments.map(\.id) == ["reply"])
        #expect(CommentThreading.rootID(of: "reply", in: comments) == "missing-root")
    }

    @Test func duplicatesAndParentCyclesDoNotHang() {
        let comments = [
            comment("a", minute: 1, parent: "b"),
            comment("b", minute: 2, parent: "a"),
            comment("a", minute: 9),
        ]
        let threads = CommentThreading.threads(comments)
        #expect(threads.flatMap(\.comments).map(\.id).sorted() == ["a", "b"])
    }

    @Test func notificationReplyTargetIsTheTopOfTheThread() {
        let reply = item(commentID: "c-reply", parentID: "c-root")
        #expect(reply.replyTarget == ReplyTarget(issueID: "issue-1", parentID: "c-root"))
        let topLevel = item(commentID: "c-root", parentID: nil)
        #expect(topLevel.replyTarget == ReplyTarget(issueID: "issue-1", parentID: "c-root"))
        #expect(item(commentID: nil, parentID: nil).replyTarget == nil)
    }

    @Test func sampleMentionCanBeRepliedToInItsThread() throws {
        let mention = try #require(SampleWorkspace.items.first { $0.id == "n-arc-482-mention" })
        let target = try #require(mention.replyTarget)
        let detail = try #require(SampleWorkspace.details[target.issueID])
        let threads = CommentThreading.threads(detail.comments)
        #expect(threads.contains { $0.id == target.parentID })
    }

    private func item(commentID: String?, parentID: String?) -> InboxItem {
        InboxItem(
            id: "n-1",
            type: "issueComment",
            category: .issue,
            createdAt: Date(timeIntervalSince1970: 0),
            actor: Person(id: "maya", displayName: "Maya Chen", avatarURL: nil),
            title: "Title",
            message: NotificationMessage(comment: MessageBody(body: "Snippet")),
            issueID: "issue-1",
            commentID: commentID,
            commentParentID: parentID
        )
    }
}

func comment(_ id: String, minute: Int, parent: String? = nil, author: String = "Maya Chen") -> IssueComment {
    IssueComment(
        id: id,
        body: "Body of \(id)",
        createdAt: Date(timeIntervalSince1970: TimeInterval(1_800_000_000 + minute * 60)),
        url: nil,
        parentID: parent,
        author: Person(id: author.lowercased(), displayName: author, avatarURL: nil)
    )
}
