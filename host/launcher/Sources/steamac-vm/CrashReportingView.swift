import AppKit
import SwiftUI

/// "Send crash reports and diagnostics" (CrashReporting): Settings > General and the SteamOS
/// setup assistant's Set Up step (CreateDiskWindowController). Bound to
/// `sendCrashReports`; the VM process applies a change right away, the supervisor before the
/// next boot or report.
struct CrashReportsToggle: View {
    @ObservedObject var settings: LauncherSettings
    /// Settings window: the "applies now" / command-line override captions.
    var showsApplies = false
    /// SteamOS setup assistant: a checkbox (Settings uses switches).
    var checkbox = false
    @State private var showDetails = false

    var body: some View {
        Text(verbatim: CrashReporting.summary)
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The "What is sent" popover (also captured by --selftest-settings).
struct WhatIsSentView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What is sent").font(.headline)
            ForEach(CrashReporting.whatIsSent.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "•")
                    Text(verbatim: CrashReporting.whatIsSent[index]).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
            }
            Text("Crash reports and diagnostics stay on this Mac; nothing is uploaded automatically in this preview.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 420, alignment: .leading)
    }
}
