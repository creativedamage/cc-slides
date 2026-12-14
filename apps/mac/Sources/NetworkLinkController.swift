import Foundation
import LocalAPI
import PresenterCore
import SwiftUI

/// Network Link: computers in a link stay in step. A click on any of them fires on all of them, while each
/// keeps its own screens and outputs. Each member listens to the others' fires feeds (the same feed a
/// backup follows) and replays what it hears; see `NetworkLink` for how a click fires once everywhere.
@MainActor
@Observable
final class NetworkLinkController {
    static let shared = NetworkLinkController()

    struct Member: Codable, Equatable, Identifiable {
        var stationHexId: String
        var name: String
        var host: String
        var port: UInt16
        /// The member turned its Network Link off: its clicks aren't replayed here until it turns it back on.
        var paused: Bool?

        var id: String { stationHexId }
    }

    enum Health: Equatable {
        case connecting, live, lost, gaveUp

        var word: String {
            switch self {
            case .connecting: "connecting"
            case .live: "live"
            case .lost: "lost"
            case .gaveUp: "gaveUp"
            }
        }
    }

    private(set) var members: [Member] = []
    private(set) var health: [String: Health] = [:]
    private(set) var lastClick: (name: String, at: Date)?
    private(set) var problem: String?

    var enabled: Bool {
        get { access(keyPath: \.members); return UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            withMutation(keyPath: \.members) { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
            newValue ? connectAll() : disconnectAll()
            Task { await tellMembers(enabled: newValue) }
        }
    }

    private static let membersKey = "link.members"
    private static let enabledKey = "link.enabled"
    private static func keyAccount(_ station: String) -> String { "link.\(station)" }

    @ObservationIgnored private var bridge: (any LocalAPIBridge)?
    @ObservationIgnored private weak var controls: ServiceControls?
    @ObservationIgnored private weak var api: LocalAPIController?
    @ObservationIgnored private var clients: [String: LocalAPIClient] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var watches: [String: (BonjourBrowser, Task<Void, Never>)] = [:]
    @ObservationIgnored private var seen = NetworkLink.Seen()

    var me: String? { controls?.appModel.machineID }
    var myName: String { controls?.appModel.computerName() ?? "This Mac" }

    private init() {
        members = UserDefaults.standard.data(forKey: Self.membersKey)
            .flatMap { try? JSONDecoder().decode([Member].self, from: $0) } ?? []
    }

    func configure(bridge: any LocalAPIBridge, controls: ServiceControls?, api: LocalAPIController) {
        self.bridge = bridge
        self.controls = controls
        self.api = api
        if enabled { connectAll() }
    }

    // MARK: - Joining and leaving

    /// Joins the link `peer` is in, with the code it shows. Returns why it didn't, or nil.
    func join(_ peer: BonjourBrowser.Peer, name: String, code: String) async -> String? {
        guard let me, let api else { return "This computer isn't ready yet." }
        guard api.running else { return "Turn on this computer's API first (Settings › API): linked computers reach each other through it." }
        let key: String
        do {
            key = try await Self.requestKey(
                APIFollowPairRequest(code: code, stationHexId: me, name: myName, purpose: NetworkLink.purpose),
                host: peer.host, port: peer.port)
        } catch {
            return error.localizedDescription
        }
        // The key the other computer listens back with.
        let back = mintKey(for: name)
        let request = APILinkJoinRequest(stationHexId: me, name: myName, host: Self.ownHost, port: api.port, token: back)
        let endpoint = LocalAPIClient.Endpoint(host: peer.host, port: peer.port, token: key)
        guard await Self.post("/v1/link/join", request, endpoint) else {
            revokeKeys(for: name)
            return "\(name) didn't accept the link. Check it's running a version with Network Link."
        }
        add(Member(stationHexId: peer.stationHexId, name: name, host: peer.host, port: peer.port), key: key)
        DiagnosticsStore.shared.note("link.joined", detail: "\(name) at \(peer.host):\(peer.port)")
        return nil
    }

    /// Another computer joined through this one.
    func receiveJoin(_ request: APILinkJoinRequest) -> Bool {
        guard request.stationHexId != me,
              api?.tokens.all.contains(where: { NetworkLink.memberName($0.name) == request.name }) == true else { return false }
        add(Member(stationHexId: request.stationHexId, name: request.name, host: request.host, port: request.port), key: request.token)
        DiagnosticsStore.shared.note("link.memberJoined", detail: request.name)
        return true
    }

    /// Leaves the link with one member, on both computers.
    func leave(_ member: Member) async {
        if let key = FollowKeyKeychain.load(account: Self.keyAccount(member.stationHexId)) {
            let endpoint = LocalAPIClient.Endpoint(host: member.host, port: member.port, token: key)
            _ = await Self.post("/v1/link/leave", APILinkMember(stationHexId: me ?? "", name: myName, health: ""), endpoint)
        }
        remove(member.stationHexId)
        DiagnosticsStore.shared.note("link.left", detail: member.name)
    }

    /// A member left the link from its side.
    func receiveLeave(_ member: APILinkMember) {
        guard members.contains(where: { $0.stationHexId == member.stationHexId }) else { return }
        remove(member.stationHexId)
        DiagnosticsStore.shared.note("link.memberLeft", detail: member.name)
    }

    /// A member turned its Network Link off or on.
    func receiveState(_ member: APILinkMember) {
        guard let index = members.firstIndex(where: { $0.stationHexId == member.stationHexId }) else { return }
        members[index].paused = member.health == "off" ? true : nil
        save()
    }

    var status: APILinkStatus {
        APILinkStatus(enabled: enabled, members: members.map {
            APILinkMember(stationHexId: $0.stationHexId, name: $0.name, health: health[$0.stationHexId]?.word ?? "off")
        })
    }

    /// Makes this computer show what `member` shows now: its live slide, media, overlays.
    func match(_ member: Member) async {
        guard let bridge, let key = FollowKeyKeychain.load(account: Self.keyAccount(member.stationHexId)) else { return }
        let endpoint = LocalAPIClient.Endpoint(host: member.host, port: member.port, token: key)
        guard let show: APIShowStatus = await Self.get("/v1/status", endpoint) else {
            problem = "Couldn't read what \(member.name) shows."
            return
        }
        await APIFireSource.$current.withValue(APIFireSource(kind: .link, name: member.name)) {
            for event in FollowReplay.catchUp(booth: show, here: bridge.showStatus()) { try? await FollowReplay.apply(event, to: bridge) }
            if let live = show.liveSlide {
                try? await bridge.fireSlide(FollowReplay.command(for: APIFireSlideCommand(
                    presentationId: live.presentationId, slideId: live.slideId,
                    serviceItemId: live.serviceItemId, occurrence: live.occurrence)))
            }
        }
        problem = nil
        DiagnosticsStore.shared.note("link.matched", detail: member.name)
    }

    func tryAgain(_ member: Member) {
        connect(member)
    }

    // MARK: - Listening

    private func add(_ member: Member, key: String) {
        FollowKeyKeychain.save(key, account: Self.keyAccount(member.stationHexId))
        members.removeAll { $0.stationHexId == member.stationHexId }
        members.append(member)
        members.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        save()
        if enabled { connect(member) }
    }

    private func remove(_ station: String) {
        disconnect(station)
        if let member = members.first(where: { $0.stationHexId == station }) { revokeKeys(for: member.name) }
        FollowKeyKeychain.clear(account: Self.keyAccount(station))
        members.removeAll { $0.stationHexId == station }
        health[station] = nil
        save()
    }

    private func connectAll() {
        for member in members { connect(member) }
    }

    private func disconnectAll() {
        for member in members { disconnect(member.stationHexId) }
    }

    private func connect(_ member: Member) {
        disconnect(member.stationHexId)
        guard let key = FollowKeyKeychain.load(account: Self.keyAccount(member.stationHexId)) else {
            health[member.stationHexId] = .gaveUp
            problem = "This computer lost its key for \(member.name). Remove it from the link and join again."
            return
        }
        let station = member.stationHexId
        let endpoint = LocalAPIClient.Endpoint(host: member.host, port: member.port, token: key)
        let client = LocalAPIClient(endpoint: endpoint, topics: [.fires])
        clients[station] = client
        health[station] = .connecting
        tasks[station] = Task { [weak self] in
            await client.start()
            for await update in client.updates {
                guard let self else { return }
                await self.handle(update, from: station)
            }
        }
    }

    private func disconnect(_ station: String) {
        tasks.removeValue(forKey: station)?.cancel()
        if let client = clients.removeValue(forKey: station) { Task { await client.stop() } }
        if let watch = watches.removeValue(forKey: station) {
            watch.1.cancel()
            watch.0.stop()
        }
        if health[station] != nil { health[station] = nil }
    }

    private func handle(_ update: LocalAPIClient.Update, from station: String) async {
        switch update {
        case .health(let reading):
            let now: Health = switch reading {
            case .connecting: .connecting
            case .live: .live
            case .lost: .lost
            case .gaveUp: .gaveUp
            }
            if health[station] != now { health[station] = now }
            if now == .gaveUp { watch(for: station) }
        case .event(.fires, let data):
            guard enabled, let event = APIFireFeed.decode(data),
                  let member = members.first(where: { $0.stationHexId == station }), member.paused != true,
                  let click = NetworkLink.click(event, from: station), click.origin != me,
                  seen.first(origin: click.origin, event: click.event) else { return }
            await replay(event, as: click, from: member)
        case .event:
            break
        }
    }

    private func replay(_ event: APIFireEvent, as click: (origin: String, event: String), from member: Member) async {
        guard let bridge else { return }
        let origin = members.first(where: { $0.stationHexId == click.origin })?.name ?? member.name
        lastClick = (origin, .now)
        do {
            try await APIFireSource.$current.withValue(APIFireSource(kind: .link, name: origin, origin: click.origin, originEvent: click.event)) {
                try await FollowReplay.apply(event, to: bridge)
            }
            problem = nil
        } catch {
            problem = "Couldn't run \(origin)'s \(event.kind.rawValue) here: \(error.localizedDescription)"
            DiagnosticsStore.shared.note("link.replayFailed", detail: "\(event.kind.rawValue) from \(origin): \(error)")
        }
    }

    /// The member stopped answering: look for it on the network again (it may have a new address).
    private func watch(for station: String) {
        guard watches[station] == nil else { return }
        let browser = BonjourBrowser(ownStationHexId: me)
        let task = Task { [weak self] in
            for await peers in browser.start() {
                guard let peer = peers.first(where: { $0.stationHexId == station }) else { continue }
                guard let self, var member = self.members.first(where: { $0.stationHexId == station }) else { return }
                member.host = peer.host
                member.port = peer.port
                if let index = self.members.firstIndex(where: { $0.stationHexId == station }) { self.members[index] = member }
                self.save()
                self.watches.removeValue(forKey: station)?.0.stop()
                self.connect(member)
                return
            }
        }
        watches[station] = (browser, task)
    }

    private func tellMembers(enabled: Bool) async {
        for member in members {
            guard let key = FollowKeyKeychain.load(account: Self.keyAccount(member.stationHexId)) else { continue }
            let endpoint = LocalAPIClient.Endpoint(host: member.host, port: member.port, token: key)
            _ = await Self.post("/v1/link/state", APILinkMember(stationHexId: me ?? "", name: myName, health: enabled ? "on" : "off"), endpoint)
        }
    }

    // MARK: - Keys

    private func mintKey(for name: String) -> String {
        revokeKeys(for: name)
        return api?.tokens.create(name: NetworkLink.tokenPrefix + name, scope: .control).secret ?? ""
    }

    private func revokeKeys(for name: String) {
        for token in api?.tokens.all ?? [] where NetworkLink.memberName(token.name) == name { api?.revokeKey(id: token.id) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(members) { UserDefaults.standard.set(data, forKey: Self.membersKey) }
    }

    // MARK: - Network

    /// This computer's name on the local network, for members to reach it.
    private static var ownHost: String {
        let host = ProcessInfo.processInfo.hostName
        return host.hasSuffix(".local") || host.contains(".") ? host : host + ".local"
    }

    private nonisolated static func requestKey(_ request: APIFollowPairRequest, host: String, port: UInt16) async throws -> String {
        var http = URLRequest(url: URL(string: "http://\(host):\(port)/v1/follow/pair")!, timeoutInterval: 10)
        http.httpMethod = "POST"
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.httpBody = try JSONEncoder().encode(request)
        let (data, response) = try await URLSession.shared.data(for: http)
        if (response as? HTTPURLResponse)?.statusCode == 200 {
            return try JSONDecoder().decode(APIFollowPairResponse.self, from: data).token
        }
        let message = (try? JSONDecoder().decode(APIError.self, from: data))?.message ?? "That computer didn't answer."
        throw APIError(status: 403, code: "pair_refused", message: message)
    }

    private nonisolated static func post(_ path: String, _ body: some Encodable, _ endpoint: LocalAPIClient.Endpoint) async -> Bool {
        var request = URLRequest(url: URL(string: "http://\(endpoint.host):\(endpoint.port)\(path)")!, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(body)
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private nonisolated static func get<T: Decodable>(_ path: String, _ endpoint: LocalAPIClient.Endpoint) async -> T? {
        var request = URLRequest(url: URL(string: "http://\(endpoint.host):\(endpoint.port)\(path)")!, timeoutInterval: 5)
        request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
