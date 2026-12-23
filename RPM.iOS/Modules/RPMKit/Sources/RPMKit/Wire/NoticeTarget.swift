import Foundation

/// What a notification opens, for a tap on its row in the bell and for a tap on its push.
public enum NoticeTarget: Equatable, Sendable {
    /// The post, read by its ids (``RPMCommunityClient/post(ownerId:postId:)``) and opened on its owner's page.
    /// `otherwise` is the person to open when the post is gone.
    case post(ownerId: String, postId: String, otherwise: String)

    /// The edit page of the reader's own profile, where a new badge can be chosen.
    case editPage

    /// A person's page.
    case person(String)

    /// Nothing to open.
    case nothing
}

extension RPMNotification {
    /// What a tap on this notification opens.
    ///
    /// A reply, a vote and a mention open their post. A row written without ``ownerId`` is read as the server
    /// writes them: a reply or a vote is about a post on the reader's own page, and a mention is in a post on the
    /// sender's page. A post that is gone opens the person who caused the notification instead.
    ///
    /// - Parameter me: the reader's user id.
    public func target(me: String) -> NoticeTarget {
        switch kind {
        case .reply, .vote:
            guard let postId, !postId.isEmpty else { return person }
            return .post(ownerId: owner(or: me), postId: postId, otherwise: fromUserId)
        case .mention:
            guard let postId, !postId.isEmpty else { return person }
            return .post(ownerId: owner(or: fromUserId), postId: postId, otherwise: fromUserId)
        case .badge:
            return .editPage
        case .friendRequest, .friendAccepted, .friendReview:
            return person
        case .other:
            return .nothing
        }
    }

    /// The page of the person who caused the notification, or nothing without one.
    private var person: NoticeTarget {
        fromUserId.isEmpty ? .nothing : .person(fromUserId)
    }

    private func owner(or fallback: String) -> String {
        if let ownerId, !ownerId.isEmpty { return ownerId }
        return fallback
    }
}
