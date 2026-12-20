import SwiftUI
import Virtualization
import MunnaCore

struct VMView: NSViewRepresentable {
    let machine: VZVirtualMachine?

    func makeNSView(context: Context) -> VZVirtualMachineView {
        let view = VZVirtualMachineView()
        view.capturesSystemKeys = true
        if #available(macOS 14.0, *) {
            view.automaticallyReconfiguresDisplay = true
        }
        return view
    }

    func updateNSView(_ view: VZVirtualMachineView, context: Context) {
        view.virtualMachine = machine
    }
}

@MainActor
struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            switch model.screen {
            case .loading:
                ProgressView()
            case .welcome:
                WelcomeView(model: model)
            case .desktop:
                desktopView
            }
        }
        .frame(minWidth: 960, minHeight: 600)
        .alert("MunnaOS Desktop Updates", isPresented: $model.showUpdateInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.updateInfoText)
        }
    }

    private var desktopView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(model.vm.statusText)
                    .font(.callout)
                    .lineLimit(1)
                Spacer()
                Button("Start") { model.startVM() }
                    .disabled(model.vm.isRunning || model.vm.isBusy || model.installedManifest == nil)
                Button("Stop") { model.stopVM() }
                    .disabled(!model.vm.isRunning)
                Button("Force stop") { model.forceStopVM() }
                    .disabled(!model.vm.isRunning)
                Button("Reset system…") { model.requestReset() }
                    .disabled(model.vm.isRunning)
                Button("Open shared folder") { model.openSharedFolder() }
            }
            .padding(8)
            Divider()
            if let update = model.availableUpdate {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.blue)
                    Text("A new version of MunnaOS Desktop (\(update.version.description)) is available.")
                        .font(.callout)
                    Spacer()
                    Button("Download") { model.openUpdateDownload() }
                    Button("Dismiss") { model.availableUpdate = nil }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                Divider()
            }
            if let error = model.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(error)
                        .font(.callout)
                    Spacer()
                    Button("Dismiss") { model.errorMessage = nil }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                Divider()
            }
            VMView(machine: model.vm.machine)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .confirmationDialog("Reset system?", isPresented: $model.showResetConfirmation, titleVisibility: .visible) {
            Button("Reset system", role: .destructive) { model.resetSystem() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes all files and programs you added inside Linux and gives you a clean system. Your downloaded Ubuntu image is kept.")
        }
    }
}

@MainActor
struct WelcomeView: View {
    @ObservedObject var model: AppModel
    @AppStorage("manifestURL") private var customManifestURL = ""

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 54))
                .foregroundStyle(.tint)
            Text("MunnaOS Desktop")
                .font(.largeTitle.bold())
            Text("A full Ubuntu desktop in a window.\nEverything you change is saved on this Mac.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            if model.isDownloading {
                if let fraction = model.progressFraction {
                    ProgressView(value: fraction)
                        .frame(width: 360)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .frame(width: 360)
                }
                Text(model.progressText)
                    .font(.callout)
                    .monospacedDigit()
                Button("Cancel") { model.cancelInstall() }
            } else {
                if let error = model.errorMessage {
                    Text(error)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 540)
                }
                Button(model.errorMessage == nil ? "Get Ubuntu" : "Try again") {
                    model.install()
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(model.manifestURL == nil)

                if model.manifestURL == nil {
                    Text("The GitHub download location is not set up yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                DisclosureGroup("Advanced") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Ubuntu download address (manifest.json)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("https://github.com/…/releases/latest/download/manifest.json",
                                  text: $customManifestURL)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 460)
                        Text("Leave empty to use the built-in location.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }
                .frame(width: 480)
            }

            Text("Uses about 12 GB of disk space after installation. The Ubuntu image downloads from GitHub.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(36)
    }
}
