// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import XCTest
@testable import ToolbarKit

@MainActor
final class LocationTextFieldTests: XCTestCase {
    private var window: UIWindow!

    override func setUp() async throws {
        try await super.setUp()
        window = nil
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    func testAcceptInlineSuggestion_commitsCompletionAndPlacesCaretAtEnd() throws {
        let subject = createFocusedSubject(text: "example")
        subject.setAutocompleteSuggestion("example.com")
        XCTAssertNotNil(subject.markedTextRange)

        subject.acceptInlineSuggestion()

        XCTAssertNil(subject.markedTextRange)
        XCTAssertEqual(subject.text, "example.com")
        let selection = try XCTUnwrap(subject.selectedTextRange)
        XCTAssertTrue(selection.isEmpty)
        XCTAssertEqual(subject.offset(from: subject.endOfDocument, to: selection.start), 0)
    }

    func testKeyCommands_withInlineSuggestion_includesRightArrow() {
        let subject = createFocusedSubject(text: "example")
        subject.setAutocompleteSuggestion("example.com")

        let inputs = subject.keyCommands?.compactMap(\.input) ?? []

        XCTAssertTrue(inputs.contains(UIKeyCommand.inputRightArrow))
    }

    func testKeyCommands_withoutInlineSuggestion_excludesRightArrow() {
        let subject = createFocusedSubject(text: "example")

        let inputs = subject.keyCommands?.compactMap(\.input) ?? []

        XCTAssertFalse(inputs.contains(UIKeyCommand.inputRightArrow))
    }

    private func createFocusedSubject(text: String) -> LocationTextField {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        let viewController = UIViewController()
        window.rootViewController = viewController
        let subject = LocationTextField(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        viewController.view.addSubview(subject)
        window.makeKeyAndVisible()
        subject.becomeFirstResponder()
        subject.text = text
        return subject
    }
}
