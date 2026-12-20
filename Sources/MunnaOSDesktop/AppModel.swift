import Foundation
import AppKit
import Combine
import MunnaCore

@MainActor
final class AppModel: ObservableObject {
    enum Screen: Equatable {
        case loading
        case welcome
        case desktop
    }

    @Published var screen: Screen = .loading
    @Published var installedManifest: BaseImageManifest?
    @Published var isDownloading = false
    @Published var progressText = ""
    @Published var progressFraction: Double?
    @Published var errorMessage: String?
    @Published var showResetConfirmation = false

    let vm = VMController()
    let profileName = AppConfig.profileName
    private var installTask: Task<Void, Never>?

    init() {
        refresh()
    }

    var manifestURL: URL? { AppConfig.manifestURL }

    func refresh() {
        if let manifest = BaseImageInstaller.installedManifests().last {
            installedManifest = manifest
            screen = .desktop
        } else {
            installedManifest = nil
            screen = .welcome
        }
    }

    // MARK: Download + install

    func install() {
        guard !isDownloading else { return }
        guard let url = manifestURL else {
            errorMessage = "The GitHub download location is not set up yet."
            return
        }
        errorMessage = nil
        isDownloading = true
        progressFraction = 0
        progressText = "Connecting to GitHub…"
        installTask?.cancel()
        installTask = Task { [weak self] in
            guard let self else { return }
            do {
                let manifest = try await Downloader.fetchManifest(from: url)
                self.progressText = "Starting the download…"
                _ = try await BaseImageInstaller.install(manifest: manifest) { [weak self] status in
                    Task { @MainActor in
                        self?.updateProgress(status)
                    }
                }
                if Task.isCancelled { return }
                self.isDownloading = false
                self.refresh()
                if let installed = self.installedManifest {
                    self.vm.start(manifest: installed, profile: self.profileName)
                }
            } catch {
                if Task.isCancelled { return }
                self.isDownloading = false
                self.progressFraction = nil
                self.progressText = ""
                self.errorMessage = Self.friendlyMessage(for: error)
            }
        }
    }

    func cancelInstall() {
        installTask?.cancel()
        installTask = nil
        isDownloading = false
        progressText = ""
        progressFraction = nil
        errorMessage = nil
    }

    private func updateProgress(_ status: InstallStatus) {
        progressFraction = status.fraction
        switch status.phase {
        case .downloadingPart(let index, let count):
            let percent = Int((status.fraction * 100).rounded())
            progressText = "Downloading Ubuntu… part \(index + 1) of \(count) (\(percent)%)"
        case .downloadingOverlayTemplate:
            progressText = "Downloading the disk template…"
        case .decompressing:
            progressText = "Unpacking Ubuntu…"
            progressFraction = nil
        case .verifying:
            progressText = "Checking the download…"
            progressFraction = nil
        case .finished:
            progressText = "Starting your desktop…"
            progressFraction = 1
        }
    }

    // MARK: Virtual machine actions (used by toolbar and menu)

    func startVM() {
        guard let manifest = installedManifest else { return }
        vm.start(manifest: manifest, profile: profileName)
    }

    func stopVM() {
        vm.requestStop()
    }

    func forceStopVM() {
        vm.forceStop()
    }

    func requestReset() {
        guard !vm.isRunning else {
            errorMessage = "Please stop the virtual machine before resetting the system."
            return
        }
        showResetConfirmation = true
    }

    func resetSystem() {
        guard !vm.isRunning else {
            errorMessage = "Please stop the virtual machine before resetting the system."
            return
        }
        do {
            try ProfileManager.resetOverlay(name: profileName)
            vm.detachStoppedMachine()
            vm.statusText = "System reset. Press Start for a clean desktop."
        } catch {
            errorMessage = Self.friendlyMessage(for: error)
        }
    }

    func openSharedFolder() {
        let url = MunnaPaths.sharedFolder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    static func friendlyMessage(for error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut,
                 .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "Could not reach the internet. Check your connection and try again."
            default:
                return "Could not reach GitHub: \(urlError.localizedDescription)"
            }
        }
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
