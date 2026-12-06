import AppKit
import SwiftUI

struct Banner: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct FullDiskAccessBanner: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Banner(
                symbol: "lock.shield.fill",
                text: "Full Disk Access is needed to read and write backups in the MobileSync folder.")
            Button("Open Privacy Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
            Text("After enabling it, quit and reopen this app.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
