// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import MozillaAppServices
import Shared
import Storage
import XCTest

@testable import Client

@MainActor
final class RustPlacesAwesomebarTests: XCTestCase {
    private var profile: MockProfile!

    override func setUp() async throws {
        try await super.setUp()
        profile = makeProfile()
        _ = profile.places.reopenIfClosed()
    }

    override func tearDown() async throws {
        profile = nil
        try await super.tearDown()
    }

    func testMatchURL_returnsVisitedOriginStartingWithQuery() async {
        visit("https://tools.percona.com/pmm/")

        let url = await matchURL("too")

        XCTAssertEqual(url, "https://tools.percona.com/")
    }

    func testMatchURL_includesOriginsVisitedOnlyOnOtherDevices() async {
        visit("https://tools.percona.com/", isRemote: true)

        let url = await matchURL("too")

        XCTAssertEqual(url, "https://tools.percona.com/")
    }

    func testMatchURL_withoutMatchingOrigin_returnsNil() async {
        visit("https://tools.percona.com/")

        let url = await matchURL("perc")

        XCTAssertNil(url)
    }

    func testSearchAwesomebar_returnsBookmarksBeforeHistory() async throws {
        visit("https://tools.percona.com/")
        let bookmarkURL = "https://www.percona.com/blog/"
        XCTAssertTrue(
            profile.places.createBookmark(
                parentGUID: BookmarkRoots.MobileFolderGUID,
                url: bookmarkURL,
                title: "Percona Blog",
                position: nil
            ).value.isSuccess
        )

        let sites = try await searchAwesomebar("percona")

        XCTAssertEqual(sites.first?.url, bookmarkURL)
        XCTAssertEqual(sites.first?.isBookmarked, true)
        XCTAssertTrue(sites.contains { $0.url == "https://tools.percona.com/" && $0.isBookmarked == false })
    }

    func testSearchAwesomebar_includesPagesVisitedOnlyOnOtherDevices() async throws {
        visit("https://tools.percona.com/", isRemote: true)

        let sites = try await searchAwesomebar("percona")

        XCTAssertEqual(sites.map(\.url), ["https://tools.percona.com/"])
    }

    func testInterruptAwesomebar_doesNotAffectLaterLookups() async {
        visit("https://tools.percona.com/")
        profile.places.interruptAwesomebar()

        let url = await matchURL("too")

        XCTAssertEqual(url, "https://tools.percona.com/")
    }

    private func visit(_ url: String, isRemote: Bool = false) {
        let observation = VisitObservation(url: url, title: "Percona Tools", visitType: .typed, isRemote: isRemote)
        XCTAssertTrue(profile.places.applyObservation(visitObservation: observation).value.isSuccess)
    }

    private func matchURL(_ query: String) async -> String? {
        await withCheckedContinuation { continuation in
            profile.places.matchURL(query: query) { continuation.resume(returning: $0) }
        }
    }

    private func searchAwesomebar(_ query: String) async throws -> [Site] {
        try await withCheckedThrowingContinuation { continuation in
            profile.places.searchAwesomebar(query: query, bookmarkLimit: 5, historyLimit: 100) {
                continuation.resume(with: $0)
            }
        }
    }
}
