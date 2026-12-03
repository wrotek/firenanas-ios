// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import Common

class SettingsNavigationController: ThemedNavigationController {
    var onEscape: (() -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        guard presentedViewController == nil else { return commands }
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleEscape))
        escape.wantsPriorityOverSystemBehavior = true
        commands.append(escape)
        return commands
    }

    @objc private func handleEscape() {
        guard presentedViewController == nil, transitionCoordinator == nil else { return }
        onEscape?()
    }

    override func accessibilityPerformEscape() -> Bool {
        guard onEscape != nil else { return false }
        handleEscape()
        return true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        NotificationCenter.default.post(name: .SettingsDismissed, object: self)
    }

    override var shouldUsePrivateOverride: Bool {
        return true
    }

    override var shouldBeInPrivateTheme: Bool {
        return false
    }

    override func applyTheme() {
        super.applyTheme()

        let theme = themeManager.resolveTheme(for: windowUUID,
                                              shouldUsePrivateOverride: shouldUsePrivateOverride,
                                              shouldBeInPrivateTheme: shouldBeInPrivateTheme)
        overrideUserInterfaceStyle = theme.type.getInterfaceStyle()
    }
}
