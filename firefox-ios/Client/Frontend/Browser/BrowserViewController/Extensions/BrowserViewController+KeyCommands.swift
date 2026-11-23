// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import ToolbarKit
import UIKit
import Common

// Naming functions: use the suffix 'KeyCommand' for an additional level of namespacing (bug 1415830)
extension BrowserViewController: AddressBarSuggestionNavigating {
    fileprivate typealias shortcuts = String.KeyboardShortcuts

    @objc
    func openSettingsKeyCommand() {
        navigationHandler?.show(settings: .general)
    }

    @objc
    func showHistoryKeyCommand() {
        showPanel(.history)
    }

    @objc
    func showDownloadsKeyCommand() {
        showPanel(.downloads)
    }

    @objc
    func showBookmarksKeyCommand() {
        showPanel(.bookmarks)
    }

    private func showPanel(_ panel: LibraryPanelType) {
        showLibrary(panel: panel)
    }

    @objc
    func openClearHistoryPanelKeyCommand() {
        navigationHandler?.show(homepanelSection: .history)
        NotificationCenter.default.post(name: .OpenClearRecentHistory, object: nil)
    }

    @objc
    func addBookmarkKeyCommand() {
        guard let tab = tabManager.selectedTab,
              let url = tab.canonicalURL?.displayURL else { return }

        if !contentContainer.hasAnyHomepage {
            addBookmark(urlString: url.absoluteString, title: tab.title)
        }
    }

    @objc
    func reloadTabKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "reload"])
        store.dispatch(GeneralBrowserAction(windowUUID: windowUUID,
                                            actionType: GeneralBrowserActionType.reloadWebsite))
    }

    @objc
    func reloadTabIgnoringCacheKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "reload-no-cache"])
        store.dispatch(GeneralBrowserAction(windowUUID: windowUUID,
                                            actionType: GeneralBrowserActionType.reloadWebsiteNoCache))
    }

    @objc
    func goBackKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "go-back"])
        guard let tab = tabManager.selectedTab, tab.canGoBack else { return }

        store.dispatch(GeneralBrowserAction(windowUUID: windowUUID,
                                            actionType: GeneralBrowserActionType.navigateBack))
    }

    @objc
    func goForwardKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "go-forward"])
        guard let tab = tabManager.selectedTab, tab.canGoForward else { return }

        store.dispatch(GeneralBrowserAction(windowUUID: windowUUID,
                                            actionType: GeneralBrowserActionType.navigateForward))
    }

    @objc
    func findInPageKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "find-in-page"])
        findInPage(withText: "")
    }

    @objc
    func findInPageAgainKeyCommand() {
        findInPage(withText: FindInPageBar.retrieveSavedText ?? "")
    }

    private func findInPage(withText text: String) {
        guard let tab = tabManager.selectedTab else { return }

        if !contentContainer.hasAnyHomepage {
            self.tab(tab, didSelectFindInPageForSelection: text)
        }
    }

    @objc
    func selectLocationBarKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "select-location-bar"])
        scrollController.showToolbars(animated: true)
        store.dispatch(ToolbarAction(windowUUID: windowUUID, actionType: ToolbarActionType.didStartEditingUrl))
    }

    @objc
    func selectSearchBarKeyCommand() {
        let field = addressToolbarContainer.separateSearchField
        guard !field.isHidden else {
            selectLocationBarKeyCommand()
            return
        }
        scrollController.showToolbars(animated: true)
        field.becomeFirstResponder()
        field.selectAll(nil)
    }

    @objc
    func newTabKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "new-tab"])

        store.dispatch(GeneralBrowserAction(windowUUID: windowUUID,
                                            actionType: GeneralBrowserActionType.addNewTab))
        keyboardPressesHandler().reset()
    }

    @objc
    func newPrivateTabKeyCommand() {
        // NOTE: We cannot and should not distinguish between "new-tab" and "new-private-tab"
        // when recording telemetry for key commands.
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "new-tab"])
        openBlankNewTab(focusLocationField: true, isPrivate: true)
        keyboardPressesHandler().reset()
    }

    @objc
    func newNormalTabKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "new-tab"])
        openBlankNewTab(focusLocationField: true, isPrivate: false)
        keyboardPressesHandler().reset()
    }

    @objc
    func closeTabKeyCommand() {
        ensureMainThread {
            TelemetryWrapper.recordEvent(category: .action,
                                         method: .press,
                                         object: .keyCommand,
                                         extras: ["action": "close-tab"])
            guard let currentTab = self.tabManager.selectedTab else { return }
            defer { self.keyboardPressesHandler().reset() }
            let isEmptyPage =
                currentTab.isFxHomeTab || currentTab.url == nil || currentTab.url?.absoluteString == "about:blank"
            if self.traitCollection.userInterfaceIdiom == .pad,
               self.tabManager.tabs.count == 1,
               isEmptyPage,
               currentTab.webView?.canGoBack != true,
               currentTab.webView?.canGoForward != true,
               !currentTab.isLoading,
               let window = self.viewIfLoaded?.window as? BrowserWindow {
                window.closeWindowAndPrivateTabs()
                return
            }
            self.tabsPanelTelemetry.tabClosed(mode: currentTab.isPrivate ? .private : .normal)
            self.tabManager.removeTab(currentTab.tabUUID)
        }
    }

    @objc
    func undoLastTabClosedKeyCommand() {
        guard let selectedTab = tabManager.selectedTab,
              !selectedTab.isPrivate,
              let lastClosedURL = profile.recentlyClosedTabs.popFirstTab()?.url
        else { return }

        let request = URLRequest(url: lastClosedURL)
        let closedTab = tabManager.addTab(request, afterTab: selectedTab, isPrivate: false)
        tabManager.selectTab(closedTab)
    }

    @objc
    func showTabTrayKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "show-tab-tray"])
        showTabTray()
    }

    @objc
    private func moveURLCompletionKeyCommand(sender: UIKeyCommand) {
        guard let input = sender.input else { return }
        moveAddressBarSuggestion(input: input)
    }

    func moveAddressBarSuggestion(input: String) {
        guard let searchController, searchController.viewIfLoaded?.superview != nil else { return }
        searchController.handleKeyCommands(input: input)
    }

    // MARK: - Tab selection

    @objc
    func nextTabKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "next-tab"])
        guard let currentTab = tabManager.selectedTab else { return }

        let tabs = currentTab.isPrivate ? tabManager.privateTabs : tabManager.normalTabs
        if let index = tabs.firstIndex(of: currentTab), index + 1 < tabs.count {
            tabManager.selectTab(tabs[index + 1])
        } else if let firstTab = tabs.first {
            tabManager.selectTab(firstTab)
        }

        keyboardPressesHandler().reset()
    }

    @objc
    func previousTabKeyCommand() {
        TelemetryWrapper.recordEvent(category: .action,
                                     method: .press,
                                     object: .keyCommand,
                                     extras: ["action": "previous-tab"])
        guard let currentTab = tabManager.selectedTab else { return }

        let tabs = currentTab.isPrivate ? tabManager.privateTabs : tabManager.normalTabs
        if let index = tabs.firstIndex(of: currentTab), index - 1 < tabs.count && index != 0 {
            tabManager.selectTab(tabs[index - 1])
        } else if let lastTab = tabs.last {
            tabManager.selectTab(lastTab)
        }

        keyboardPressesHandler().reset()
    }

    @objc
    func selectFirstTab() {
        selectTab(number: 0)
    }

    @objc
    private func selectTabTwo() {
        selectTab(number: 1)
    }

    @objc
    private func selectTabThree() {
        selectTab(number: 2)
    }

    @objc
    private func selectTabFour() {
        selectTab(number: 3)
    }

    @objc
    private func selectTabFive() {
        selectTab(number: 4)
    }

    @objc
    private func selectTabSix() {
        selectTab(number: 5)
    }

    @objc
    private func selectTabSeven() {
        selectTab(number: 6)
    }

    @objc
    private func selectTabEight() {
        selectTab(number: 7)
    }

    @objc
    func selectLastTab() {
        guard let currentTab = tabManager.selectedTab else { return }

        let tabs = currentTab.isPrivate ? tabManager.privateTabs : tabManager.normalTabs
        selectTab(number: tabs.count - 1)
    }

    /// Select a certain tab number - If number is greater than the present number of tabs, select the last tab
    /// - Parameter number: The 0 indexed tab number to select
    private func selectTab(number: Int) {
        guard let currentTab = tabManager.selectedTab else { return }

        let tabs = currentTab.isPrivate ? tabManager.privateTabs : tabManager.normalTabs
        // Do not continue if the index of the new tab to select is the current one
        guard let currentTabIndex = tabs.firstIndex(of: currentTab), currentTabIndex != number else { return }

        if tabs.count > number {
            tabManager.selectTab(tabs[number])
            keyboardPressesHandler().reset()
        } else if let lastTab = tabs.last {
            tabManager.selectTab(lastTab)
            keyboardPressesHandler().reset()
        }
    }

    // MARK: Zoom

    @objc
    func zoomIn() {
        guard !contentContainer.hasAnyHomepage else { return }

        let zoomValue = zoomManager.zoomIn()
        zoomPageBar?.updateZoomLabel(zoomValue: zoomValue)
    }

    @objc
    func zoomOut() {
        guard !contentContainer.hasAnyHomepage else { return }

        let zoomValue = zoomManager.zoomOut()
        zoomPageBar?.updateZoomLabel(zoomValue: zoomValue)
    }

    @objc
    func resetZoom() {
        guard !contentContainer.hasAnyHomepage else { return }

        zoomManager.resetZoom()
    }

    // MARK: - KeyCommands

    override var keyCommands: [UIKeyCommand]? {
        let overridesTextEditing = [
            UIKeyCommand(
                action: #selector(nextTabKeyCommand),
                input: UIKeyCommand.inputRightArrow,
                modifierFlags: [.command, .shift]
            ),
            UIKeyCommand(
                action: #selector(previousTabKeyCommand),
                input: UIKeyCommand.inputLeftArrow,
                modifierFlags: [.command, .shift]
            ),
            UIKeyCommand(
                action: #selector(goBackKeyCommand),
                input: UIKeyCommand.inputLeftArrow,
                modifierFlags: .command
            ),
            UIKeyCommand(
                action: #selector(goForwardKeyCommand),
                input: UIKeyCommand.inputRightArrow,
                modifierFlags: .command
            ),
        ]

        let windowShortcuts = [
            UIKeyCommand(action: #selector(nextTabKeyCommand), input: "]", modifierFlags: [.command, .shift]),
            UIKeyCommand(action: #selector(previousTabKeyCommand), input: "[", modifierFlags: [.command, .shift]),
            UIKeyCommand(action: #selector(showTabTrayKeyCommand), input: "\\", modifierFlags: [.command, .shift]),
        ]

        overridesTextEditing.forEach { $0.wantsPriorityOverSystemBehavior = true }
        windowShortcuts.forEach { $0.wantsPriorityOverSystemBehavior = true }

        var commands = [
            UIKeyCommand(action: #selector(undoLastTabClosedKeyCommand), input: "t", modifierFlags: [.command, .shift]),
            UIKeyCommand(action: #selector(newNormalTabKeyCommand), input: "n", modifierFlags: [.command, .shift]),
            UIKeyCommand(action: #selector(zoomIn), input: "=", modifierFlags: .command),
            UIKeyCommand(
                action: #selector(reloadTabIgnoringCacheKeyCommand),
                input: UIKeyCommand.f5,
                modifierFlags: .control
            ),
            UIKeyCommand(action: #selector(selectTabTwo), input: "2", modifierFlags: .command),
            UIKeyCommand(action: #selector(selectTabThree), input: "3", modifierFlags: .command),
            UIKeyCommand(action: #selector(selectTabFour), input: "4", modifierFlags: .command),
            UIKeyCommand(action: #selector(selectTabFive), input: "5", modifierFlags: .command),
            UIKeyCommand(action: #selector(selectTabSix), input: "6", modifierFlags: .command),
            UIKeyCommand(action: #selector(selectTabSeven), input: "7", modifierFlags: .command),
            UIKeyCommand(action: #selector(selectTabEight), input: "8", modifierFlags: .command),
        ] + windowShortcuts

        if let searchController, searchController.viewIfLoaded?.superview != nil {
            var inputs = [UIKeyCommand.inputDownArrow, UIKeyCommand.inputUpArrow]
            if searchController.hasSelectedSuggestion {
                inputs.append("\r")
            }
            commands += inputs.map { input in
                let command = UIKeyCommand(action: #selector(moveURLCompletionKeyCommand(sender:)), input: input)
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
        }

        let isEditingText = tabManager.selectedTab?.isEditing ?? false

        if !isEditingText {
            return commands + overridesTextEditing
        }
        return commands
    }

    // MARK: Keyboards + Link click shortcuts
    @available(iOS 13.4, *)
    func navigateLinkShortcutIfNeeded(url: URL) -> Bool {
        var shouldCancelHandler = false

        // Open tab in background || Open in new tab
        if keyboardPressesHandler().isOnlyCmdPressed || keyboardPressesHandler().isCmdAndShiftPressed {
            guard let isPrivate = tabManager.selectedTab?.isPrivate else { return shouldCancelHandler }
            let selectNewTab = !keyboardPressesHandler().isOnlyCmdPressed
                               && keyboardPressesHandler().isCmdAndShiftPressed
            homePanelDidRequestToOpenInNewTab(url, isPrivate: isPrivate, selectNewTab: selectNewTab)
            shouldCancelHandler = true

        // Download Link
        } else if keyboardPressesHandler().isOnlyOptionPressed, let currentTab = tabManager.selectedTab {
            // This checks if download is a blob, if yes, begin blob download process
            if !DownloadContentScript.requestBlobDownload(url: url, tab: currentTab) {
                // if not a blob, set pendingDownloadWebView and load the request in
                // the webview, which will trigger the WKWebView navigationResponse
                // delegate function and eventually downloadHelper.open()
                self.pendingDownloadWebView = currentTab.webView
                let request = URLRequest(url: url)
                currentTab.webView?.load(request)
            }
            shouldCancelHandler = true
        }

        return shouldCancelHandler
    }
}
