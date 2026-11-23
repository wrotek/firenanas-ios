// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

final class PersonalScriptUITests: BaseTestCase {
    func testCommandSSavesFocusedEditor() {
        navigator.nowAt(NewTabScreen)
        navigator.goto(SettingsScreen)
        app.staticTexts["Userscripts"].waitAndTap()
        app.buttons["Add userscript"].waitAndTap()
        app.buttons["New script"].waitAndTap()
        let editor = app.textViews["Userscripts.Source"]
        editor.waitAndTap()
        let name = "Keyboard-" + UUID().uuidString.prefix(8)
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText("// ==UserScript==\n// @name \(name)\n// @match https://example.com/*\n// ==/UserScript==")
        editor.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(app.cells.staticTexts[String(name)].firstMatch.waitForExistence(timeout: 5))
    }

    func testReloadRunsSavedScriptInOpenTab() {
        navigator.nowAt(NewTabScreen)
        navigator.openURL("https://example.com/")
        waitUntilPageLoad()
        navigator.goto(SettingsScreen)
        app.staticTexts["Userscripts"].waitAndTap()
        app.buttons["Add userscript"].waitAndTap()
        app.buttons["New script"].waitAndTap()
        let editor = app.textViews["Userscripts.Source"]
        editor.waitAndTap()
        let marker = "Reload-" + UUID().uuidString.prefix(8)
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText("""
        // ==UserScript==
        // @name \(marker)
        // @match https://example.com/*
        // @run-at document-start
        // ==/UserScript==
        addEventListener('DOMContentLoaded', () => document.body.textContent = '\(marker)');
        """)
        editor.typeKey("s", modifierFlags: .command)
        app.navigationBars["Userscripts"].buttons["Settings"].waitAndTap()
        app.navigationBars["Settings"].buttons[AccessibilityIdentifiers.Settings.navigationBarItem].waitAndTap()
        app.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(app.webViews.staticTexts[String(marker)].waitForExistence(timeout: 20))
    }

    func testCreateAndRunFromSettings() {
        navigator.nowAt(NewTabScreen)
        navigator.goto(SettingsScreen)
        app.staticTexts["Userscripts"].waitAndTap()
        app.buttons["Add userscript"].waitAndTap()
        app.buttons["New script"].waitAndTap()
        let editor = app.textViews["Userscripts.Source"]
        editor.waitAndTap()
        let name = "UITest-" + UUID().uuidString.prefix(8)
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText("""
        // ==UserScript==
        // @name \(name)
        // @match https://example.com/*
        // ==/UserScript==
        document.body.innerHTML = '<h1>\(name)</h1>'
        """)
        app.navigationBars.buttons["Save"].waitAndTap()
        XCTAssertTrue(app.cells.staticTexts[String(name)].firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        navigator.nowAt(NewTabScreen)
        navigator.openURL("https://example.com/")
        XCTAssertTrue(app.webViews.staticTexts[String(name)].firstMatch.waitForExistence(timeout: 25))
        navigator.goto(SettingsScreen)
        app.staticTexts["Userscripts"].waitAndTap()
        let row = app.cells.containing(.staticText, identifier: String(name)).firstMatch
        row.swipeLeft()
        app.buttons["Delete"].waitAndTap()
        XCTAssertFalse(row.exists)
    }
}
