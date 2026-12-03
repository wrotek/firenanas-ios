// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

class BrowserWindow: UIWindow {
    let uuid: WindowUUID
    private var safeAreaDebugGuides: SafeAreaDebugGuides?

    private var isClosingFromKeyboard = false

    @objc func closeWindowAndPrivateTabs() {
        guard !isClosingFromKeyboard, windowScene != nil else { return }
        isClosingFromKeyboard = true
        AppEventQueue.wait(for: .tabRestoration(uuid)) { [weak self] in
            Task { @MainActor in
                guard let self, let scene = self.windowScene else { return }
                guard let manager = (AppContainer.shared.resolve() as WindowManager).tabManager(for: self.uuid) else {
                    self.isClosingFromKeyboard = false
                    return
                }
                await manager.discardPrivateTabsForWindowClose()
                UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil) { error in
                    self.isClosingFromKeyboard = false
                    DefaultLogger.shared.log("Could not close window: \(error.localizedDescription)",
                                             level: .warning,
                                             category: .lifecycle)
                }
            }
        }
    }

    override var canBecomeFirstResponder: Bool {
        escapeDismissibleViewController != nil
    }

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        guard escapeDismissibleViewController != nil else { return commands }
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape,
                                  modifierFlags: [],
                                  action: #selector(dismissPresentedViewControllerKeyCommand))
        escape.wantsPriorityOverSystemBehavior = true
        commands.append(escape)
        return commands
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        updateFirstResponderForEscapeAfterTransition()
    }

    override func willRemoveSubview(_ subview: UIView) {
        super.willRemoveSubview(subview)
        // Also called while the window deallocates, when it must not be captured.
        guard windowScene != nil, isFirstResponder else { return }
        updateFirstResponderForEscapeAfterTransition()
    }

    private func updateFirstResponderForEscapeAfterTransition() {
        DispatchQueue.main.async { [weak self] in
            guard let coordinator = self?.topPresentedViewController?.transitionCoordinator else {
                self?.updateFirstResponderForEscape()
                return
            }
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                DispatchQueue.main.async { self?.updateFirstResponderForEscape() }
            }
        }
    }

    /// While a popup is up and nothing has focus, UIKit has no responder to deliver Escape to,
    /// so the window holds first responder until the popup goes away or something else takes focus.
    private func updateFirstResponderForEscape() {
        if escapeDismissibleViewController == nil {
            if isFirstResponder { resignFirstResponder() }
        } else if !hasFirstResponder {
            becomeFirstResponder()
        }
    }

    private var hasFirstResponder: Bool {
        FirstResponderProbe.found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.reportAsFirstResponder), to: nil, from: nil, for: nil)
        return FirstResponderProbe.found != nil
    }

    private var topPresentedViewController: UIViewController? {
        var top = rootViewController?.presentedViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    /// The topmost presented view controller, unless the system already handles Escape for it or it is mid-transition.
    private var escapeDismissibleViewController: UIViewController? {
        guard let top = topPresentedViewController,
              !(top is UIAlertController),
              !top.isBeingPresented,
              !top.isBeingDismissed
        else { return nil }
        return top
    }

    @objc
    private func dismissPresentedViewControllerKeyCommand() {
        guard let presented = escapeDismissibleViewController, presented.transitionCoordinator == nil else { return }
        if presented.accessibilityPerformEscape() { return }
        guard let presentationController = presented.presentationController,
              presentationController is UISheetPresentationController
                || presentationController is UIPopoverPresentationController
        else { return }
        dismissLikeSwipe(presented, presentationController: presentationController)
    }

    /// Mirrors the delegate callbacks UIKit sends when the user swipes a sheet down or taps outside a popover,
    /// so coordinators and routers clean up exactly as they would for that gesture.
    private func dismissLikeSwipe(_ presented: UIViewController, presentationController: UIPresentationController) {
        let delegate = presentationController.delegate
        if presented.isModalInPresentationIncludingChildren
            || delegate?.presentationControllerShouldDismiss?(presentationController) == false {
            delegate?.presentationControllerDidAttemptToDismiss?(presentationController)
            return
        }
        delegate?.presentationControllerWillDismiss?(presentationController)
        presented.presentingViewController?.dismiss(animated: true) {
            delegate?.presentationControllerDidDismiss?(presentationController)
        }
    }

    var showsSafeAreaDebugGuides: Bool {
        get { safeAreaDebugGuides != nil }
        set {
            guard newValue != showsSafeAreaDebugGuides else { return }
            if newValue {
                let guides = SafeAreaDebugGuides()
                safeAreaDebugGuides = guides
                layer.addSublayer(guides.layer)
                setNeedsLayout()
            } else {
                safeAreaDebugGuides?.layer.removeFromSuperlayer()
                safeAreaDebugGuides = nil
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        safeAreaDebugGuides?.update(in: self)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        guard safeAreaDebugGuides != nil else { return }
        setNeedsLayout()
    }

    init(frame: CGRect, uuid: WindowUUID) {
        self.uuid = uuid
        super.init(frame: frame)
    }

    init(windowScene: UIWindowScene, uuid: WindowUUID) {
        self.uuid = uuid
        super.init(windowScene: windowScene)
    }

    required init?(coder: NSCoder) {
        assertionFailure("init(coder:) currently unsupported for BrowserWindow")
        self.uuid = .unavailable
        super.init(coder: coder)
    }
}

@MainActor
private enum FirstResponderProbe {
    static weak var found: UIResponder?
}

private extension UIResponder {
    @objc
    func reportAsFirstResponder() {
        FirstResponderProbe.found = self
    }
}

private extension UIViewController {
    var isModalInPresentationIncludingChildren: Bool {
        isModalInPresentation || children.contains { $0.isModalInPresentationIncludingChildren }
    }
}

struct SceneSetupHelper {
    @MainActor
    func configureWindowFor(_ scene: UIScene,
                            windowUUID: WindowUUID,
                            screenshotServiceDelegate: UIScreenshotServiceDelegate) -> UIWindow {
        guard let windowScene = (scene as? UIWindowScene) else {
            return BrowserWindow(frame: .zero, uuid: windowUUID)
        }

        windowScene.screenshotService?.delegate = screenshotServiceDelegate

        let window = BrowserWindow(windowScene: windowScene, uuid: windowUUID)

        // Setting the initial theme correctly as we don't have a window attached yet to let ThemeManager set it
        let themeManager: ThemeManager = AppContainer.shared.resolve()
        themeManager.setWindow(window, for: windowUUID)
        window.overrideUserInterfaceStyle = themeManager.getCurrentTheme(for: windowUUID).type.getInterfaceStyle()

        return window
    }

    @MainActor
    func createNavigationController() -> UINavigationController {
        let navigationController = RootNavigationController()
        navigationController.isNavigationBarHidden = true
        navigationController.edgesForExtendedLayout = UIRectEdge(rawValue: 0)

        return navigationController
    }
}

class RootNavigationController: UINavigationController {
    // Forward status bar appearance decisions to the top view controller. By default, UINavigationController ignores
    // child view controllers’ preferStatusBarHidden values. Overriding this ensures that the top view controller controls
    // whether the status bar is hidden.
    override var childForStatusBarHidden: UIViewController? {
        return topViewController
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return topViewController?.supportedInterfaceOrientations ?? .allButUpsideDown
    }
}
