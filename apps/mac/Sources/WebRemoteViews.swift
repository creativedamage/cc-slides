import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Settings › API › Web remote: the address (and a QR code) to open on a phone, the pairing code, and paired remotes.
struct WebRemoteControl: View {
    let api: LocalAPIController

    @State private var showing = false

    var body: some View {
        HStack(spacing: 8) {
            if !api.remoteNames.isEmpty {
                Menu("Paired") {
                    ForEach(api.remoteNames, id: \.self) { name in
                        Button("Forget \(name)") { api.forgetRemote(name) }
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .fixedSize()
            }
            Button("Connect a Remote\u{2026}") { showing = true }
                .disabled(!api.running)
        }
        .sheet(isPresented: $showing) { WebRemoteSheet(api: api) }
    }
}

struct WebRemoteSheet: View {
    let api: LocalAPIController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect a remote").font(.headline)
            Text("Any phone, tablet or laptop on this network can run the show: slides, next and back, clears, messages and timers. Nothing to install.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 18) {
                if let qr = Self.qrCode(api.remoteAddress) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 150, height: 150)
                        .accessibilityLabel("QR code for \(api.remoteAddress)")
                }
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
                    GridRow(alignment: .firstTextBaseline) {
                        Text("1.").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Scan the code with the phone's camera, or open:")
                            HStack {
                                Text(api.remoteAddress)
                                    .font(.callout.monospaced())
                                    .textSelection(.enabled)
                                Button("Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(api.remoteAddress, forType: .string)
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    GridRow(alignment: .firstTextBaseline) {
                        Text("2.").foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("Enter this code:")
                            Text(api.pairingCode).font(.title2.monospacedDigit().weight(.semibold))
                            Button("New Code") { api.newPairingCode() }
                                .controlSize(.small)
                        }
                    }
                }
            }
            Text("The remote can run the show but can't change your presentations. Forget it here any time.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}
