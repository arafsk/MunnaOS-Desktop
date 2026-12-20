import Foundation
import Virtualization
import MunnaCore

/// Builds and runs the virtual machine.
/// Disk order matters: first disk = base image (read-only), second = overlay (read-write).
@MainActor
final class VMController: NSObject, ObservableObject, VZVirtualMachineDelegate {
    @Published var machine: VZVirtualMachine?
    @Published var statusText = "Stopped"
    @Published var isRunning = false
    @Published var isBusy = false

    func start(manifest: BaseImageManifest, profile: String) {
        guard !isRunning, !isBusy else { return }
        do {
            let base = MunnaPaths.baseImage(id: manifest.id)
            guard FileManager.default.fileExists(atPath: base.path) else {
                statusText = "The Ubuntu image is missing. Please download it again."
                return
            }
            let template = MunnaPaths.overlayTemplate(id: manifest.id)
            let templateURL = FileManager.default.fileExists(atPath: template.path) ? template : nil
            let paths = try ProfileManager.ensureProfile(name: profile,
                                                         baseImageID: manifest.id,
                                                         template: templateURL)
            let config = try makeConfiguration(manifest: manifest, base: base, profile: paths)
            try config.validate()

            let vm = VZVirtualMachine(configuration: config)
            vm.delegate = self
            machine = vm
            isBusy = true
            statusText = "Starting your desktop…"
            vm.start { [weak self] result in
                Task { @MainActor in
                    guard let self else { return }
                    self.isBusy = false
                    switch result {
                    case .success:
                        self.isRunning = true
                        self.statusText = "Running"
                    case .failure(let error):
                        self.isRunning = false
                        self.machine = nil
                        self.statusText = "Could not start: \(error.localizedDescription)"
                    }
                }
            }
        } catch {
            machine = nil
            isRunning = false
            isBusy = false
            statusText = "Could not start: \(error.localizedDescription)"
        }
    }

    /// Ask Linux to shut down politely.
    func requestStop() {
        guard let vm = machine, vm.canRequestStop else {
            statusText = "The system cannot shut down politely right now. Use Force Stop."
            return
        }
        do {
            try vm.requestStop()
            statusText = "Shutting down…"
        } catch {
            statusText = "Could not shut down: \(error.localizedDescription)"
        }
    }

    /// Stop immediately (like holding the power button).
    func forceStop() {
        guard let vm = machine else { return }
        statusText = "Force stopping…"
        vm.stop { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.isRunning = false
                self.isBusy = false
                if let error {
                    self.statusText = "Could not stop: \(error.localizedDescription)"
                } else {
                    self.statusText = "Stopped"
                }
            }
        }
    }

    func detachStoppedMachine() {
        machine = nil
        isRunning = false
        isBusy = false
    }

    private func makeConfiguration(manifest: BaseImageManifest,
                                   base: URL,
                                   profile: ProfilePaths) throws -> VZVirtualMachineConfiguration {
        let c = VZVirtualMachineConfiguration()

        // CPU and memory: half the Mac's cores (min 2), about a third of RAM (min 4 GB), clamped to Apple's limits.
        let cores = ProcessInfo.processInfo.processorCount
        let wantedCPU = max(cores / 2, 2)
        c.cpuCount = min(max(wantedCPU, VZVirtualMachineConfiguration.minimumAllowedCPUCount),
                         VZVirtualMachineConfiguration.maximumAllowedCPUCount)
        let wantedMemory = max(ProcessInfo.processInfo.physicalMemory / 3, 4 * 1024 * 1024 * 1024)
        c.memorySize = min(max(wantedMemory, VZVirtualMachineConfiguration.minimumAllowedMemorySize),
                           VZVirtualMachineConfiguration.maximumAllowedMemorySize)

        // Boot: generic ARM64 platform + UEFI with a per-profile variable store and machine identifier.
        let platform = VZGenericPlatformConfiguration()
        platform.machineIdentifier = try loadOrCreateMachineIdentifier(at: profile.machineIdentifier)
        c.platform = platform

        let boot = VZEFIBootLoader()
        if FileManager.default.fileExists(atPath: profile.efiVars.path) {
            boot.variableStore = VZEFIVariableStore(url: profile.efiVars)
        } else {
            boot.variableStore = try VZEFIVariableStore(creatingVariableStoreAt: profile.efiVars)
        }
        c.bootLoader = boot

        // Disks: base READ-ONLY (vda), then overlay READ-WRITE (vdb).
        let baseAtt = try VZDiskImageStorageDeviceAttachment(url: base, readOnly: true)
        let overlayAtt = try VZDiskImageStorageDeviceAttachment(url: profile.overlay, readOnly: false)
        c.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: baseAtt),
                            VZVirtioBlockDeviceConfiguration(attachment: overlayAtt)]

        // Network (NAT)
        let net = VZVirtioNetworkDeviceConfiguration()
        net.attachment = VZNATNetworkDeviceAttachment()
        c.networkDevices = [net]

        // Display
        let gpu = VZVirtioGraphicsDeviceConfiguration()
        gpu.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1920, heightInPixels: 1200)]
        c.graphicsDevices = [gpu]

        // Keyboard and mouse
        c.keyboards = [VZUSBKeyboardConfiguration()]
        c.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]

        // Sound (output only; microphone would need extra permission)
        let sound = VZVirtioSoundDeviceConfiguration()
        let out = VZVirtioSoundDeviceOutputStreamConfiguration()
        out.sink = VZHostAudioOutputStreamSink()
        sound.streams = [out]
        c.audioDevices = [sound]

        // Housekeeping devices
        c.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        c.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]

        // Clipboard sharing through the SPICE agent (guest needs spice-vdagent).
        if #available(macOS 14.0, *) {
            let spice = VZVirtioConsoleDeviceConfiguration()
            let port = VZVirtioConsolePortConfiguration()
            port.name = VZSpiceAgentPortAttachment.spiceAgentPortName
            port.isConsole = false
            port.attachment = VZSpiceAgentPortAttachment()
            spice.ports[0] = port
            c.consoleDevices = [spice]
        }

        // Shared folder (virtiofs tag "macshare", mounted at /mnt/macshare in Linux).
        let shareDir = MunnaPaths.sharedFolder
        if (try? FileManager.default.createDirectory(at: shareDir, withIntermediateDirectories: true)) != nil {
            let shared = VZSharedDirectory(url: shareDir, readOnly: false)
            let share = VZSingleDirectoryShare(directory: shared)
            let fs = VZVirtioFileSystemDeviceConfiguration(tag: "macshare")
            fs.share = share
            c.directorySharingDevices = [fs]
        }

        return c
    }

    private func loadOrCreateMachineIdentifier(at url: URL) throws -> VZGenericMachineIdentifier {
        if let data = try? Data(contentsOf: url),
           let existing = VZGenericMachineIdentifier(dataRepresentation: data) {
            return existing
        }
        let created = VZGenericMachineIdentifier()
        try created.dataRepresentation.write(to: url, options: .atomic)
        return created
    }

    // MARK: VZVirtualMachineDelegate
    nonisolated func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        Task { @MainActor in
            self.isRunning = false
            self.isBusy = false
            self.statusText = "Stopped"
        }
    }

    nonisolated func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
        Task { @MainActor in
            self.isRunning = false
            self.isBusy = false
            self.statusText = "Stopped with error: \(error.localizedDescription)"
        }
    }
}
