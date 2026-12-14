import AppKit

/// "Reset System (keep files)" (Settings > Advanced): typed confirmation and the account the
/// next first boot recreates over the existing `/home`. The VM is stopped by the caller.
enum ResetPrompt {
    static func present(reset: ((UbuntuConfigDisk.Config) -> Void)?) {
        guard let reset else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Reset the system and keep your files?")
        alert.informativeText = String(localized: "MunnaOS Desktop stops Ubuntu, rebuilds the system from the downloaded image, and installs the desktop again on the next start (15–25 minutes, needs the internet). Files and settings in /home are kept. Applications and system changes are removed.")
        alert.addButton(withTitle: String(localized: "Reset and Restart"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        let user = NSTextField(string: "")
        let password = NSSecureTextField(string: "")
        let confirm = NSSecureTextField(string: "")
        let keymap = NSTextField(string: "us")
        let typed = NSTextField(string: "")
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: String(localized: "User name")), user],
            [NSTextField(labelWithString: String(localized: "Password")), password],
            [NSTextField(labelWithString: String(localized: "Repeat password")), confirm],
            [NSTextField(labelWithString: String(localized: "Keyboard layout")), keymap],
            [NSTextField(labelWithString: String(localized: "Type RESET to confirm")), typed],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 240
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.frame = NSRect(x: 0, y: 0, width: 420, height: 120)
        alert.accessoryView = grid
        NSApp.activate(ignoringOtherApps: true)

        while true {
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let name = user.stringValue.trimmingCharacters(in: .whitespaces)
            let problem: String?
            if name.isEmpty {
                problem = String(localized: "Choose the user name to recreate.")
            } else if name.range(of: "^[a-z_][a-z0-9_-]{0,31}$", options: .regularExpression) == nil {
                problem = String(localized: "Use lowercase letters, digits, _ or -, starting with a letter.")
            } else if password.stringValue.isEmpty {
                problem = String(localized: "Choose a password.")
            } else if password.stringValue != confirm.stringValue {
                problem = String(localized: "The passwords do not match.")
            } else if typed.stringValue != "RESET" {
                problem = String(localized: "Type RESET in the confirmation field.")
            } else {
                problem = nil
            }
            if let problem {
                let error = NSAlert()
                error.messageText = String(localized: "The system was not reset")
                error.informativeText = problem
                error.runModal()
                continue
            }
            reset(UbuntuConfigDisk.Config(user: name,
                                          password: password.stringValue,
                                          hostname: InstallerModel.accountName(ProcessInfo.processInfo.hostName),
                                          timezone: TimeZone.current.identifier,
                                          keymap: keymap.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
                                              ? "us" : keymap.stringValue.trimmingCharacters(in: .whitespaces),
                                          locale: InstallerModel.posixLocale(Locale.current.identifier),
                                          testMarker: nil))
            return
        }
    }
}
