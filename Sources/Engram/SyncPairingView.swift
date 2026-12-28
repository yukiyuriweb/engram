import AppKit
import SwiftUI

struct SyncPairingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: EngramStore

    @State private var hostInput: String = LocalSyncServer.detectTailscaleIPv4() ?? "127.0.0.1"

    private var pairingURL: String {
        let host = hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return "" }
        return LocalSyncServer.pairingURLString(
            host: host,
            port: LocalSyncServer.defaultPort,
            token: store.syncServerToken
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "Direct Sync (Tailscale)"))
                .font(.headline)

            Text(String(localized: "Share feeds, saved articles, assets, and read state directly with Engram for Android over Tailscale. Only Tailscale and loopback addresses with the bearer token are accepted."))
                .font(.callout)
                .foregroundStyle(.secondary)

            Toggle(String(localized: "Enable Local Sync Server"), isOn: $store.syncServerEnabled)

            if let error = store.syncServerError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Text(String(localized: "Host / Tailscale IP"))
                    .frame(width: 140, alignment: .leading)
                TextField("100.x.y.z", text: $hostInput)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Text(String(localized: "Port"))
                    .frame(width: 140, alignment: .leading)
                Text("\(LocalSyncServer.defaultPort)")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text(String(localized: "Token"))
                    .frame(width: 140, alignment: .leading)
                Text(store.syncServerToken)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button(String(localized: "Regenerate")) {
                    store.regenerateSyncToken()
                }
            }

            if store.syncServerEnabled,
               store.syncServerError == nil,
               let qr = LocalSyncServer.makeQRCodeImage(from: pairingURL) {
                HStack {
                    Spacer()
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 196, height: 196)
                        .padding(8)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                    Spacer()
                }
                .padding(.top, 4)
                Text(String(localized: "Scan this QR code in Engram for Android to pair."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            HStack {
                Button(String(localized: "Copy Pairing URL")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pairingURL, forType: .string)
                }
                .disabled(pairingURL.isEmpty)
                Spacer()
                Button(String(localized: "Done")) {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
