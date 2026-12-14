import Foundation

/// Fast checks for the first-boot/first-run path: a failed install must be visible and never
/// report "ready", the installer window must show the failure, and the supervisor must give the
/// first-run VM its network. Runs from `--selftest-settings`.
enum UbuntuFirstBootSelfCheck {
    static func run() -> [String] {
        var failures: [String] = []

        // BootProgress: a failed guest install is a failed boot, not a desktop that became ready.
        let progress = BootProgress()
        var failure: String?
        var ready = false
        progress.onBootFailure = { failure = $0 }
        progress.onReady = { ready = true }
        progress.consoleLine("munnaos-install: 30 Installing desktop")
        progress.consoleLine("munnaos-install: failed apt update")
        if progress.state.stageId != "boot-failed" {
            failures.append("first boot: a failed install is not a failed stage (\(progress.state.stageId))")
        }
        if failure == nil { failures.append("first boot: a failed install did not report onBootFailure") }
        progress.consoleLine("Reached target Multi-User System.")
        progress.consoleLine("munnaos login:")
        if ready { failures.append("first boot: a failed install reported ready") }

        // The installer window sees the same line instead of staying on "First boot" forever.
        let model = InstallerModel(preview: .firstBoot)
        model.consoleLine("munnaos-install: failed desktop packages")
        if case .failed = model.phase {} else {
            failures.append("installer: a failed install is not shown (\(model.phase))")
        }

        // The supervisor must start gvproxy for the first run too: the installer boots a VM.
        if !Supervisor.networkProxyEnabled(network: true, needsDisk: true) {
            failures.append("supervisor: no network for the first-run VM")
        }
        if Supervisor.networkProxyEnabled(network: false, needsDisk: true) {
            failures.append("supervisor: network proxy starts when networking is off")
        }

        // Reset progress: the window distinguishes downloading a missing base image from the
        // root rebuild, and shows the percentage of the current stage.
        var reset = ResetProgressState()
        if reset.phase != .preparing || reset.fraction != 0 {
            failures.append("reset progress: initial state is \(reset.phase)")
        }
        reset.apply(0.2)
        if reset.phase != .downloading || reset.fraction != 0.2 || !reset.detail.hasPrefix("44%") {
            failures.append("reset progress: download state is \(reset.phase) \(reset.detail)")
        }
        reset.apply(0.45 + 0.55 * 0.5)
        if reset.phase != .rebuilding || abs(reset.fraction - 0.725) > 1e-9 || !reset.detail.hasPrefix("50%") {
            failures.append("reset progress: rebuild state is \(reset.phase) \(reset.detail)")
        }
        let resetModel = ResetProgressModel()
        resetModel.update(0.1)
        if resetModel.state.phase != .downloading { failures.append("reset progress: model did not update") }

        // The installer form validates the locale field it shows.
        let form = InstallerModel(preview: .form)
        form.password = "secret"
        form.confirmPassword = "secret"
        form.locale = "   "
        if form.validation != String(localized: "Choose a locale.") {
            failures.append("installer: an empty locale is not rejected (\(form.validation ?? "nil"))")
        }
        return failures
    }
}
