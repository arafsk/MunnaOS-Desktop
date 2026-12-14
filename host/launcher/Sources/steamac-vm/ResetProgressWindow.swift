import AppKit
import Combine
import SwiftUI

/// Progress of the between-boots reset queued by Settings > Advanced ("Reset System (keep files)").
/// The supervisor shows it while the root partition is rebuilt; when the cached `<disk>.zst` is
/// missing or stale, the base image is downloaded again first.
struct ResetProgressState: Equatable {
    enum Phase: Equatable { case preparing, downloading, rebuilding }

    private(set) var phase: Phase = .preparing
    private(set) var fraction = 0.0

    init() {}

    /// Preview/test state at a given overall progress (0...1).
    init(fraction: Double) {
        apply(fraction)
    }

    mutating func apply(_ value: Double) {
        fraction = min(max(value, 0), 1)
        phase = fraction < UbuntuReset.downloadShare ? .downloading : .rebuilding
    }

    var title: String {
        switch phase {
        case .preparing: return String(localized: "Preparing the reset…")
        case .downloading: return String(localized: "Downloading the Ubuntu image…")
        case .rebuilding: return String(localized: "Rebuilding the system…")
        }
    }

    var detail: String {
        switch phase {
        case .preparing:
            return String(localized: "Files in /home are kept.")
        case .downloading:
            let pct = Int((min(fraction, UbuntuReset.downloadShare) / UbuntuReset.downloadShare * 100).rounded())
            return String(localized: "\(pct)% downloaded")
        case .rebuilding:
            let share = 1 - UbuntuReset.downloadShare
            let pct = Int(((fraction - UbuntuReset.downloadShare) / share * 100).rounded())
            return String(localized: "\(pct)% rebuilt")
        }
    }
}

final class ResetProgressModel: ObservableObject {
    @Published var state = ResetProgressState()

    func update(_ fraction: Double) {
        var next = state
        next.apply(fraction)
        state = next
    }
}

struct ResetProgressView: View {
    @ObservedObject var model: ResetProgressModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Resetting Ubuntu…").font(.title2.bold())
            Text("The system is rebuilt from the base image while your files in /home are kept.")
                .fixedSize(horizontal: false, vertical: true)
            ProgressView(value: model.state.fraction)
            Text(model.state.title).font(.headline)
            Text(model.state.detail).font(.callout).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 420, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The small progress window the supervisor shows during a queued reset, before the next VM
/// process starts. `run` stays on the main thread and pumps a modal loop while `work` runs on a
/// background queue; it returns once the window closed and rethrows `work`'s error.
final class ResetProgressWindowController: NSObject {
    let window: NSWindow
    let model: ResetProgressModel

    init(previewFraction: Double? = nil) {
        model = ResetProgressModel()
        if let previewFraction { model.update(previewFraction) }
        window = NSWindow(contentViewController: NSHostingController(rootView: ResetProgressView(model: model)))
        super.init()
        window.title = String(localized: "Resetting Ubuntu…")
        window.styleMask = [.titled]
        window.isReleasedWhenClosed = false
    }

    func update(_ fraction: Double) { model.update(fraction) }
    func snapshot() -> NSBitmapImageRep? { SettingsWindowController.snapshot(window) }

    static func run(_ work: @escaping (@escaping (Double) -> Void) throws -> Void) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate(ignoringOtherApps: true)
        let controller = ResetProgressWindowController()
        controller.window.center()
        controller.window.makeKeyAndOrderFront(nil)
        var outcome: Result<Void, Error>?
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<Void, Error>
            do {
                try work { fraction in DispatchQueue.main.async { controller.update(fraction) } }
                result = .success(())
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async {
                outcome = result
                app.stopModal()
            }
        }
        app.runModal(for: controller.window)
        controller.window.orderOut(nil)
        _ = app.setActivationPolicy(.accessory)
        try outcome?.get()
    }
}
