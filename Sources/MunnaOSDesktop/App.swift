import SwiftUI

@main
struct MunnaOSDesktopApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("MunnaOS Desktop") {
            ContentView(model: model)
                .frame(minWidth: 960, minHeight: 600)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Virtual Machine") {
                Button("Start") { model.startVM() }
                    .disabled(model.vm.isRunning || model.vm.isBusy || model.installedManifest == nil)
                Button("Stop") { model.stopVM() }
                    .disabled(!model.vm.isRunning)
                Button("Force Stop") { model.forceStopVM() }
                    .disabled(!model.vm.isRunning)
                Divider()
                Button("Reset System…") { model.requestReset() }
                    .disabled(model.vm.isRunning)
                Button("Open Shared Folder") { model.openSharedFolder() }
                Divider()
                Button("Check for Updates…") { model.checkForUpdates(userInitiated: true) }
                    .disabled(model.isCheckingForUpdates)
            }
        }
    }
}
