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

    func testSetSuggestionPreview_highlightsRemainderOfMatchingCandidate() throws {
        let subject = createFocusedSubject(text: "oct")

        subject.setSuggestionPreview(["https://octopus.example.com/", "octopus.example.com/"])

        XCTAssertEqual(subject.text, "octopus.example.com/")
        let marked = try XCTUnwrap(subject.markedTextRange)
        XCTAssertEqual(subject.text(in: marked), "opus.example.com/")
    }

    func testSetSuggestionPreview_replacesPreviousPreview() throws {
        let subject = createFocusedSubject(text: "oct")
        subject.setSuggestionPreview(["octopus.example.com/"])

        subject.setSuggestionPreview(["october"])

        XCTAssertEqual(subject.text, "october")
        let marked = try XCTUnwrap(subject.markedTextRange)
        XCTAssertEqual(subject.text(in: marked), "ober")
    }

    func testSetSuggestionPreview_withoutMatch_restoresTypedText() {
        let subject = createFocusedSubject(text: "oct")
        subject.setSuggestionPreview(["octopus.example.com/"])

        subject.setSuggestionPreview([])

        XCTAssertEqual(subject.text, "oct")
        XCTAssertNil(subject.markedTextRange)
    }

    func testSelectAllThenDelete_withInlineSuggestion_clearsWholeText() {
        let subject = createFocusedSubject(text: "too")
        subject.setAutocompleteSuggestion("tools.percona.com")

        subject.selectAll(nil)
        subject.deleteBackward()

        XCTAssertEqual(subject.text, "")
        XCTAssertNil(subject.markedTextRange)
    }

    func testDeleteBackward_withInlineSuggestion_removesOnlyCompletion() {
        let subject = createFocusedSubject(text: "too")
        subject.setAutocompleteSuggestion("tools.percona.com")

        subject.deleteBackward()

        XCTAssertEqual(subject.text, "too")
        XCTAssertNil(subject.markedTextRange)
    }

    func testInsertText_continuingInlineSuggestion_keepsRemainderHighlighted() throws {
        let subject = createFocusedSubject(text: "too")
        subject.setAutocompleteSuggestion("tools.percona.com")

        subject.insertText("l")

        XCTAssertEqual(subject.text, "tools.percona.com")
        let marked = try XCTUnwrap(subject.markedTextRange)
        XCTAssertEqual(subject.text(in: marked), "s.percona.com")
    }

    func testInsertText_continuingInlineSuggestionInOtherCase_keepsTypedCharacters() throws {
        let subject = createFocusedSubject(text: "too")
        subject.setAutocompleteSuggestion("tools.percona.com")

        subject.insertText("L")

        XCTAssertEqual(subject.text, "tooLs.percona.com")
        let marked = try XCTUnwrap(subject.markedTextRange)
        XCTAssertEqual(subject.text(in: marked), "s.percona.com")
    }

    func testInsertText_divergingFromInlineSuggestion_replacesIt() {
        let subject = createFocusedSubject(text: "too")
        subject.setAutocompleteSuggestion("tools.percona.com")

        subject.insertText("t")

        XCTAssertEqual(subject.text, "toot")
        XCTAssertNil(subject.markedTextRange)
    }

    func testInsertText_typingLastSuggestedCharacter_leavesPlainText() {
        let subject = createFocusedSubject(text: "example.co")
        subject.setAutocompleteSuggestion("example.com")

        subject.insertText("m")

        XCTAssertEqual(subject.text, "example.com")
        XCTAssertNil(subject.markedTextRange)
    }

    func testInsertText_continuingInlineSuggestion_reportsTypedText() {
        let delegate = MockLocationTextFieldDelegate()
        let subject = createFocusedSubject(text: "too")
        subject.autocompleteDelegate = delegate
        subject.setAutocompleteSuggestion("tools.percona.com")
        let reported = expectation(description: "Typed text is reported without the suggestion")
        delegate.onEnterText = { text in
            if text == "tool" { reported.fulfill() }
        }

        subject.insertText("l")

        wait(for: [reported], timeout: 1)
    }

    func testSetAutocompleteSuggestion_whileShowingSuggestion_replacesIt() throws {
        let subject = createFocusedSubject(text: "to")
        subject.setAutocompleteSuggestion("tormer.com")

        subject.setAutocompleteSuggestion("tools.percona.com")

        XCTAssertEqual(subject.text, "tools.percona.com")
        let marked = try XCTUnwrap(subject.markedTextRange)
        XCTAssertEqual(subject.text(in: marked), "ols.percona.com")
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

@MainActor
private final class MockLocationTextFieldDelegate: LocationTextFieldDelegate {
    var onEnterText: ((String) -> Void)?

    func locationTextFieldDidEnterText(_ text: String) {
        onEnterText?(text)
    }

    func locationTextFieldShouldReturn(_ textField: LocationTextField) -> Bool { true }
    func locationTextFieldShouldClear() -> Bool { true }
    func locationTextFieldDidBeginEditing(_ textField: UITextField) {}
    func locationTextFieldDidEndEditing() {}
    func locationTextFieldNeedsSearchReset() {}
    func locationTextFieldDidDisplayEditingAccessoryButton(_ button: UIButton, contextualHintType: String) {}
    func locationTextFieldDidHideEditingAccessoryButton() {}
}
