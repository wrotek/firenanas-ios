// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest
@testable import Common

final class InlineCompletionTests: XCTestCase {
    func testSuffix_returnsRemainderOfFirstMatchingCandidate() {
        let candidates = ["https://octopus.senuto.com/", "octopus.senuto.com/", "senuto.com/"]
        XCTAssertEqual(InlineCompletion.suffix(completing: "oct", from: candidates), "opus.senuto.com/")
    }

    func testSuffix_ignoresCaseButKeepsCandidateCasing() {
        XCTAssertEqual(InlineCompletion.suffix(completing: "Czy za", from: ["czy za Złomowanie"]), " Złomowanie")
    }

    func testSuffix_returnsNilWithoutLongerPrefixMatch() {
        XCTAssertNil(InlineCompletion.suffix(completing: "abc", from: ["abc", "xabcd"]))
        XCTAssertNil(InlineCompletion.suffix(completing: "", from: ["abc"]))
        XCTAssertNil(InlineCompletion.suffix(completing: "abc", from: []))
    }
}
