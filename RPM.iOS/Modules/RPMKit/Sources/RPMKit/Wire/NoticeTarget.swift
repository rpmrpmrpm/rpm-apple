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

/// What a ``NoticeTarget/post(ownerId:postId:otherwise:)`` target opens once its post has been asked for.
public enum PostOpening: Equatable, Sendable {
    /// The post, on its owner's page.
    case post(RPMPost)

    /// A person's page.
    case person(String)

    /// Nothing to open.
    case nothing

    /// - Parameters:
    ///   - read: the answer to ``RPMCommunityClient/post(ownerId:postId:)``. `nil` means the post is gone.
    ///   - ownerId: the owner of the post that was asked for.
    ///   - otherwise: the person to open when the post is gone.
    ///   - me: the reader's user id.
    ///   - loaded: the copy of the post that the open page already holds, if it holds one.
    ///
    /// When the read fails, someone else's page opens: it is read fresh when it opens and shows its own trouble
    /// line. The reader's own page is already open and is not read again, so opening it would show nothing. The
    /// copy it holds opens instead, or nothing when it holds none.
    public init(read: Result<RPMPost?, any Error>, ownerId: String, otherwise: String, me: String, loaded: RPMPost?) {
        switch read {
        case .success(let post?): self = .post(post)
        case .success(nil): self = .person(otherwise)
        case .failure where ownerId != me: self = .person(ownerId)
        case .failure: self = loaded.map(PostOpening.post) ?? .nothing
        }
    }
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
