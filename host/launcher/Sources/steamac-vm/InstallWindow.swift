import AppKit
import Combine
import SwiftUI

/// In-app installer (first run without a disk): a small form, then download/verify/write
/// progress, then the guest's first boot. `onInstalled` hands the disk and config disk to
/// main.swift, which boots the VM with the config disk attached.
final class InstallerModel: ObservableObject {
    enum Stage: Equatable {
        case download, check, write

        init(_ step: UbuntuInstall.Step) {
            switch step {
            case .download: self = .download
            case .check: self = .check
            case .write: self = .write
            }
        }

        var title: String {
            switch self {
            case .download: return String(localized: "Downloading Ubuntu…")
            case .check: return String(localized: "Checking the download…")
            case .write: return String(localized: "Preparing the disk…")
            }
        }
    }

    enum Phase: Equatable {
        case welcome
        case form
        case working(Stage)
        case firstBoot
        case ready
        case failed(String)
    }

    @Published var phase: Phase = .welcome
    @Published var diskPath = AppBundle.appSupportDir + "/munnaos.img"
    @Published var homeGiB = 64
    @Published var user = ""
    @Published var password = ""
    @Published var confirmPassword = ""
    @Published var hostname = ""
    @Published var timezone = "UTC"
    @Published var keymap = "us"
    @Published var locale = "en_US.UTF-8"
    @Published var fraction = 0.0
    @Published var detail = ""
    @Published var firstBootFraction = 0.0
    @Published var firstBootText = ""

    var onInstalled: ((UbuntuInstall.Installed) -> Void)?
    var onQuit: (() -> Void)?
    var onReady: (() -> Void)?

    private var task: Task<Void, Never>?

    init() {
        user = Self.accountName(NSUserName())
        hostname = Self.accountName(ProcessInfo.processInfo.hostName)
        timezone = TimeZone.current.identifier
        locale = Self.posixLocale(Locale.current.identifier)
    }

    /// Fixed values for `--selftest-settings` captures; nothing runs.
    init(preview phase: Phase) {
        user = "munnaos"
        hostname = "munnaos"
        timezone = "UTC"
        locale = "en_US.UTF-8"
        diskPath = "/Users/you/Library/Application Support/com.arafsk.munnaos/munnaos.img"
        homeGiB = 64
        self.phase = phase
        switch phase {
        case .working(.download):
            fraction = 0.42
            detail = "62.4 MB of 148.8 MB"
        case .working(.write):
            fraction = 0.81
            detail = "12.1 GB of 16.0 GB"
        case .firstBoot:
            firstBootFraction = 0.3
            firstBootText = "30 Installing desktop"
        case .failed(let message):
            self.phase = .failed(message)
        default:
            break
        }
    }

    var config: UbuntuConfigDisk.Config {
        UbuntuConfigDisk.Config(user: user.trimmingCharacters(in: .whitespaces),
                                password: password,
                                hostname: hostname.trimmingCharacters(in: .whitespaces),
                                timezone: timezone,
                                keymap: keymap,
                                locale: locale,
                                testMarker: nil)
    }

    /// `nil` when the form can be submitted; otherwise what to fix.
    var validation: String? {
        let name = user.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return String(localized: "Choose a user name.") }
        guard name.range(of: "^[a-z_][a-z0-9_-]{0,31}$", options: .regularExpression) != nil else {
            return String(localized: "Use lowercase letters, digits, _ or -, starting with a letter.") }
        if password.isEmpty { return String(localized: "Choose a password.") }
        if password != confirmPassword { return String(localized: "The passwords do not match.") }
        if hostname.trimmingCharacters(in: .whitespaces).isEmpty { return String(localized: "Choose a computer name.") }
        if !(8...4096).contains(homeGiB) { return String(localized: "Home storage must be 8–4096 GiB.") }
        if diskPath.trimmingCharacters(in: .whitespaces).isEmpty { return String(localized: "Choose where to keep the disk.") }
        if locale.trimmingCharacters(in: .whitespaces).isEmpty { return String(localized: "Choose a locale.") }
        return nil
    }

    /// "Choose…" next to the disk path: a save panel to pick a folder and file name for the disk.
    func chooseDisk() {
        let panel = NSSavePanel()
        panel.title = String(localized: "Choose where to keep the disk")
        panel.prompt = String(localized: "Choose")
        panel.canCreateDirectories = true
        let name = (diskPath as NSString).lastPathComponent
        panel.nameFieldStringValue = name.isEmpty ? "munnaos.img" : name
        let directory = (diskPath as NSString).deletingLastPathComponent
        if !directory.isEmpty {
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            panel.directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        }
        if panel.runModal() == .OK, let url = panel.url { diskPath = url.path }
    }

    func start(manifest: UbuntuImageManifest) {
        guard validation == nil, task == nil else { return }
        let disk = diskPath
        do {
            try FileManager.default.createDirectory(atPath: (disk as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        phase = .working(.download)
        fraction = 0
        detail = ""
        let config = config
        let home = homeGiB
        task = Task { [weak self] in
            do {
                let installed = try await UbuntuInstall.prepare(diskPath: disk, manifest: manifest, config: config,
                                                                rootGiB: 32, homeGiB: home, force: false) { step, value in
                    let stage = Stage(step)
                    Task { @MainActor [weak self] in self?.update(stage, value) }
                }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.task = nil
                    self.phase = .firstBoot
                    self.firstBootFraction = 0
                    self.firstBootText = String(localized: "Starting Ubuntu for the first time…")
                    self.onInstalled?(installed)
                }
            } catch is CancellationError {
                await MainActor.run { [weak self] in
                    self?.task = nil
                    self?.phase = .form
                }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.task = nil
                    self?.phase = .failed(message)
                }
            }
        }
    }

    private func update(_ stage: Stage, _ value: Double) {
        phase = .working(stage)
        fraction = min(max(value, 0), 1)
        detail = stage == .download
            ? String(localized: "\(Int(fraction * 100))% downloaded")
            : String(localized: "\(Int(fraction * 100))% written")
    }

    func cancel() {
        task?.cancel()
    }

    func quit() {
        cancel()
        onQuit?()
    }

    /// First-boot console lines from the guest installer (`munnaos-install: <pct> <text>`).
    func consoleLine(_ line: String) {
        guard case .firstBoot = phase, let range = line.range(of: "munnaos-install: ") else { return }
        let rest = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("failed") {
            let reason = rest.dropFirst("failed".count).trimmingCharacters(in: .whitespaces)
            phase = .failed(reason.isEmpty
                ? String(localized: "The desktop install failed. Quit and start MunnaOS Desktop to retry.")
                : String(localized: "The desktop install failed: \(reason). Quit and start MunnaOS Desktop to retry."))
            return
        }
        if rest == "done" {
            firstBootFraction = 0.95
            firstBootText = String(localized: "Starting the desktop…")
            return
        }
        let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
        guard let percent = Int(parts.first ?? "") else { return }
        firstBootFraction = Double(min(100, max(0, percent))) / 100 * 0.9
        if parts.count > 1 { firstBootText = parts[1] }
    }

    func finish() {
        guard case .firstBoot = phase else { return }
        phase = .ready
        firstBootFraction = 1
        onReady?()
    }

    // MARK: - Defaults from the Mac

    static func accountName(_ raw: String) -> String {
        var name = raw.lowercased().prefix(while: { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        if let first = name.first, !first.isLetter { name = "user" + name }
        return name.isEmpty ? "munnaos" : String(name.prefix(32))
    }

    /// `en_US` -> `en_US.UTF-8` (Ubuntu's locale names).
    static func posixLocale(_ identifier: String) -> String {
        let base = identifier.split(separator: "@").first.map(String.init) ?? identifier
        return base.contains(".") ? base : base + ".UTF-8"
    }
}

struct InstallerView: View {
    @ObservedObject var model: InstallerModel
    let manifest: UbuntuImageManifest?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Install MunnaOS Desktop")
                .font(.largeTitle.bold())
            Group {
                switch model.phase {
                case .welcome: welcome
                case .form: form
                case .working(let stage): working(stage)
                case .firstBoot: firstBoot
                case .ready: ready
                case .failed(let message): failure(message)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 560, height: 600, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MunnaOS Desktop runs a full Ubuntu desktop in a virtual machine on this Mac. "
                 + "The installer downloads about 150 MB, prepares the disk, and then Ubuntu installs its desktop on first boot.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Home storage is kept when you later reset the system.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Continue") { model.phase = .form }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Disk")
                    HStack(spacing: 8) {
                        TextField("Disk image", text: $model.diskPath).textFieldStyle(.roundedBorder)
                        Button("Choose…") { model.chooseDisk() }
                    }
                }
                GridRow {
                    Text("Home storage")
                    HStack {
                        Stepper(value: $model.homeGiB, in: 8...4096, step: 8) {
                            Text("\(model.homeGiB) GiB")
                        }
                        Text("system 32 GiB").font(.callout).foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("User name")
                    TextField("User name", text: $model.user).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Password")
                    SecureField("Password", text: $model.password).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Repeat password")
                    SecureField("Password", text: $model.confirmPassword).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Computer name")
                    TextField("Computer name", text: $model.hostname).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Time zone")
                    TextField("Time zone", text: $model.timezone).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Locale")
                    TextField("Locale", text: $model.locale).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Keyboard")
                    TextField("Keyboard layout", text: $model.keymap).textFieldStyle(.roundedBorder)
                }
            }
            if let problem = model.validation {
                Text(problem).font(.callout).foregroundStyle(.orange)
            }
            HStack {
                Button("Quit") { model.quit() }
                Spacer()
                Button("Install") {
                    if let manifest { model.start(manifest: manifest) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.validation != nil || manifest == nil)
            }
        }
    }

    private func working(_ stage: InstallerModel.Stage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(stage.title).font(.headline)
            ProgressView(value: model.fraction)
            Text(model.detail).font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { model.cancel() }
            }
        }
    }

    private var firstBoot: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ubuntu is installing its desktop").font(.headline)
            ProgressView(value: model.firstBootFraction)
            Text(model.firstBootText).font(.callout).foregroundStyle(.secondary)
            Text("This takes 15–25 minutes and needs an internet connection. "
                 + "You can keep using the Mac; the virtual machine keeps installing.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ubuntu is ready").font(.headline)
            Text("MunnaOS Desktop starts the desktop when you press Start.").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Start") {
                    model.onReady?()
                }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Quit") { model.quit() }
                Spacer()
                Button("Try Again") { model.phase = .form }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// The installer window. `runModal` returns the prepared disk (nil when the user quit); the
/// window then stays on screen through the guest's first boot until `finish`.
final class InstallerWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let model: InstallerModel
    private var installed: UbuntuInstall.Installed?

    init(manifest: UbuntuImageManifest?) {
        model = InstallerModel()
        window = NSWindow(contentViewController: NSHostingController(rootView: InstallerView(model: model, manifest: manifest)))
        super.init()
        window.title = String(localized: "Install MunnaOS Desktop")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        model.onInstalled = { [weak self] installed in
            self?.installed = installed
            self?.window.title = String(localized: "Installing Ubuntu…")
            NSApplication.shared.stopModal()
        }
        model.onQuit = { [weak self] in
            self?.window.orderOut(nil)
            NSApplication.shared.stopModal()
        }
        model.onReady = { [weak self] in
            self?.portrait()
            self?.window.orderOut(nil)
        }
    }

    /// Self-test only: a window with fixed form values and no image manifest.
    init(preview phase: InstallerModel.Phase) {
        model = InstallerModel(preview: phase)
        let manifest = UbuntuImageManifest(release: "test", url: "https://example.invalid/ubuntu.img.zst",
                                           sha256: String(repeating: "0", count: 64), bytes: 1 << 30)
        window = NSWindow(contentViewController: NSHostingController(rootView: InstallerView(model: model, manifest: manifest)))
        super.init()
        window.title = String(localized: "Install MunnaOS Desktop")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
    }

    func preview(_ phase: InstallerModel.Phase) {
        model.reset(to: phase)
    }

    func run() -> UbuntuInstall.Installed? {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.runModal(for: window)
        return installed
    }

    func consoleLine(_ line: String) { model.consoleLine(line) }
    func finish() { model.finish() }

    func snapshot() -> NSBitmapImageRep? { SettingsWindowController.snapshot(window) }

    private func portrait() {
        // Keep the window's final frame; only the phase changes.
        window.title = String(localized: "MunnaOS Desktop")
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        switch model.phase {
        case .welcome, .form, .failed:
            model.quit()
        case .working:
            model.cancel()
            window.orderOut(nil)
            NSApplication.shared.stopModal()
        case .firstBoot, .ready:
            window.orderOut(nil)
        }
        return false
    }
}

extension InstallerModel {
    /// `--selftest-settings` reset between captures. Preview windows only.
    func reset(to phase: Phase) {
        self.phase = phase
        fraction = 0.42
        detail = String(localized: "62.4 MB of 148.8 MB")
        firstBootFraction = 0.3
        firstBootText = "30 Installing desktop"
    }

    /// User-visible installer strings (the branding gate checks them for Steam words).
    static let allStrings: [String] = [
        "Install MunnaOS Desktop",
        "Downloading Ubuntu…", "Checking the download…", "Preparing the disk…",
        "Continue", "Install", "Cancel", "Quit", "Try Again", "Start",
        "Choose…", "Locale",
        "Ubuntu is installing its desktop", "Ubuntu is ready",
    ]
}
