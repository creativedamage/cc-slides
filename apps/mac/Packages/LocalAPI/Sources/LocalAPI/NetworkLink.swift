import Foundation

/// Network Link: a group of computers that stay in step. A click on any of them (a slide, a clear, media,
/// an overlay, a message, a timer, a combo, audio) fires on all of them, and each computer keeps its own
/// screens. Every member listens to every other member's fires feed and replays what it hears.
///
/// A replay is published again on the replaying computer's own feed (source `.link`, with the click's
/// origin), so a click also reaches members that aren't linked to its origin directly. `Seen` makes sure a
/// click fires once per computer however many paths it arrives by, and never comes back to where it started.
public enum NetworkLink {
    public static let purpose = "link"
    public static let tokenPrefix = "Link: "

    /// The member a key was made for ("Link: Booth" → "Booth").
    public static func memberName(_ tokenName: String) -> String? {
        tokenName.hasPrefix(tokenPrefix) ? String(tokenName.dropFirst(tokenPrefix.count)) : nil
    }

    /// Which click an event is: the computer it first happened on and its number there.
    /// `sender` is the member whose feed it came from. nil means it isn't a click to pass on.
    public static func click(_ event: APIFireEvent, from sender: String) -> (origin: String, event: String)? {
        guard FollowReplay.replays(event) else { return nil }
        switch event.source.kind {
        case .link:
            guard let origin = event.source.origin, let id = event.source.originEvent else { return nil }
            return (origin, id)
        case .follow:
            // A backup copying its booth isn't a click of its own.
            return nil
        default:
            return (sender, "\(event.seq)@\(Int((event.at * 1000).rounded()))")
        }
    }

    /// The clicks this computer has replayed (or made), so each fires once.
    public struct Seen: Sendable {
        private var order: [String] = []
        private var set: Set<String> = []
        private let limit: Int

        public init(limit: Int = 2000) {
            self.limit = limit
        }

        /// True the first time a click is heard; false for repeats.
        public mutating func first(origin: String, event: String) -> Bool {
            let key = "\(origin)/\(event)"
            guard set.insert(key).inserted else { return false }
            order.append(key)
            if order.count > limit {
                set.remove(order.removeFirst())
            }
            return true
        }
    }
}

/// Sent by a computer joining a Network Link, with the key the other computer uses to listen back.
public struct APILinkJoinRequest: Codable, Sendable, Equatable {
    public var stationHexId: String
    public var name: String
    public var host: String
    public var port: UInt16
    public var token: String

    public init(stationHexId: String, name: String, host: String, port: UInt16, token: String) {
        self.stationHexId = stationHexId
        self.name = name
        self.host = host
        self.port = port
        self.token = token
    }
}

/// A Network Link member, as `GET /v1/link` lists it.
public struct APILinkMember: Codable, Sendable, Equatable {
    public var stationHexId: String
    public var name: String
    public var health: String

    public init(stationHexId: String, name: String, health: String) {
        self.stationHexId = stationHexId
        self.name = name
        self.health = health
    }
}

public struct APILinkStatus: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var members: [APILinkMember]

    public init(enabled: Bool, members: [APILinkMember]) {
        self.enabled = enabled
        self.members = members
    }
}
