import LocalAPI
import SwiftUI

/// Settings › Backup › Network Link: on/off, join a link, this computer's code, and each member.
struct NetworkLinkControl: View {
    let api: LocalAPIController?

    @State private var joining = false
    @State private var showingCode = false
    @State private var removing: NetworkLinkController.Member?

    var body: some View {
        let link = NetworkLinkController.shared
        HStack(spacing: 8) {
            Menu("Options") {
                Button("Join a Link\u{2026}") { joining = true }
                Button("Show This Computer's Code\u{2026}") { showingCode = true }
                if !link.members.isEmpty {
                    Divider()
                    ForEach(link.members) { member in
                        Menu(member.name) {
                            Button("Show What \(member.name) Shows Now") { Task { await link.match(member) } }
                            if link.health[member.stationHexId] == .gaveUp || link.health[member.stationHexId] == .lost {
                                Button("Try Again") { link.tryAgain(member) }
                            }
                            Divider()
                            Button("Remove from Link\u{2026}", role: .destructive) { removing = member }
                        }
                    }
                }
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .fixedSize()
            Toggle("Network Link", isOn: Binding(get: { link.enabled }, set: { link.enabled = $0 }))
                .settingsToggle()
                .disabled(link.members.isEmpty && !link.enabled)
        }
        .sheet(isPresented: $joining) { NetworkLinkJoinSheet(api: api) }
        .sheet(isPresented: $showingCode) { NetworkLinkCodeSheet(api: api) }
        .confirmationDialog("Remove \(removing?.name ?? "") from the link?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let removing { Task { await link.leave(removing) } }
            }
        } message: {
            Text("Clicks stop passing between this computer and \(removing?.name ?? "it") until one joins the other again.")
        }
    }
}

/// The code another computer enters to join this computer's link.
struct NetworkLinkCodeSheet: View {
    let api: LocalAPIController?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Link another computer").font(.headline)
            Text("Linked computers stay in step: a click on any of them fires on all of them. Each keeps its own screens and outputs, so two Macs can run different screens showing the same thing. Every linked computer needs the same presentations and media.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let api, api.running {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
                    GridRow {
                        Text("1.").foregroundStyle(.secondary)
                        Text("On the other Mac, open Settings › Backup › Network Link.")
                    }
                    GridRow {
                        Text("2.").foregroundStyle(.secondary)
                        Text("Click Options › Join a Link\u{2026} and pick \(NetworkLinkController.shared.myName).")
                    }
                    GridRow(alignment: .firstTextBaseline) {
                        Text("3.").foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("Enter this code:")
                            Text(api.pairingCode).font(.title2.monospacedDigit().weight(.semibold))
                            Button("New Code") { api.newPairingCode() }
                                .controlSize(.small)
                        }
                    }
                }
            } else if let api {
                HStack {
                    Text("Linked computers reach each other through the API, which is off.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Turn On the API") { api.enabled = true }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

/// Joins the link of a computer found on this network, with the code it shows.
struct NetworkLinkJoinSheet: View {
    let api: LocalAPIController?

    @Environment(\.dismiss) private var dismiss
    @State private var peers: [BonjourBrowser.Peer] = []
    @State private var picked: String?
    @State private var code = ""
    @State private var working = false
    @State private var problem: String?

    private var peer: BonjourBrowser.Peer? { peers.first { $0.stationHexId == picked } }

    var body: some View {
        let link = NetworkLinkController.shared
        VStack(alignment: .leading, spacing: 14) {
            Text("Join a Network Link").font(.headline)
            Text("This computer and the one you pick will stay in step, along with every computer already linked to it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if api?.running != true {
                HStack {
                    Text("Linked computers reach each other through the API, which is off here.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Turn On the API") { api?.enabled = true }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Computer")
                    if peers.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Looking on this network\u{2026}").foregroundStyle(.secondary)
                        }
                    } else {
                        Picker("Computer", selection: $picked) {
                            ForEach(peers, id: \.stationHexId) { peer in
                                Text(Self.name(peer)).tag(Optional(peer.stationHexId))
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                GridRow {
                    Text("Code \(peer.map(Self.name) ?? "it") shows")
                    TextField("0000", text: $code)
                        .frame(width: 70)
                        .font(.body.monospacedDigit())
                }
            }
            Text("The other computer shows its code under Options › Show This Computer's Code\u{2026}")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Join") { join(link) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(peer == nil || code.count != 4 || working || api?.running != true)
            }
        }
        .padding(20)
        .frame(width: 460)
        .task { await browse(link) }
    }

    private static func name(_ peer: BonjourBrowser.Peer) -> String {
        peer.stationName ?? peer.name
    }

    private func browse(_ link: NetworkLinkController) async {
        let browser = BonjourBrowser(ownStationHexId: link.me)
        defer { browser.stop() }
        for await found in browser.start() {
            let linked = Set(link.members.map(\.stationHexId))
            peers = found.filter { !linked.contains($0.stationHexId) }.sorted { Self.name($0) < Self.name($1) }
            if picked == nil || !peers.contains(where: { $0.stationHexId == picked }) { picked = peers.first?.stationHexId }
        }
    }

    private func join(_ link: NetworkLinkController) {
        guard let peer else { return }
        working = true
        problem = nil
        Task {
            defer { working = false }
            if let refused = await link.join(peer, name: Self.name(peer), code: code) {
                problem = refused
                return
            }
            if !link.enabled { link.enabled = true }
            dismiss()
        }
    }
}
