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

    func testSearchAwesomebar_ranksVisitedPagesAboveUnvisitedBookmarks() async throws {
        visit("https://tools.percona.com/")
        let bookmarkURL = "https://notes.example.org/databases"
        createBookmark(url: bookmarkURL, title: "Percona notes")

        let sites = try await searchAwesomebar("percona")

        XCTAssertEqual(sites.map(\.url), ["https://tools.percona.com/", bookmarkURL])
        XCTAssertEqual(sites.map(\.isBookmarked), [false, true])
    }

    func testSearchAwesomebar_marksVisitedBookmarkOnceWithBookmarkTitle() async throws {
        visit("https://tools.percona.com/")
        createBookmark(url: "https://tools.percona.com/", title: "My Percona")

        let sites = try await searchAwesomebar("percona")

        XCTAssertEqual(sites.map(\.url), ["https://tools.percona.com/"])
        XCTAssertEqual(sites.first?.isBookmarked, true)
        XCTAssertEqual(sites.first?.title, "My Percona")
    }

    func testMergeAwesomebarResults_keepsHistoryOrderAndAppendsUnvisitedBookmarks() {
        let history = [
            Site.createBasicSite(url: "https://daily.example/", title: "Daily"),
            Site.createBasicSite(url: "https://saved.example/", title: "Saved page"),
            Site.createBasicSite(url: "https://daily.example/", title: "Daily")
        ]
        let bookmarks = [
            Site.createBasicSite(url: "https://unvisited.example/", title: "Unvisited", isBookmarked: true),
            Site.createBasicSite(url: "https://saved.example/", title: "", isBookmarked: true)
        ]

        let merged = RustPlaces.mergeAwesomebarResults(bookmarks: bookmarks, history: history)

        XCTAssertEqual(merged.map(\.url), [
            "https://daily.example/",
            "https://saved.example/",
            "https://unvisited.example/"
        ])
        XCTAssertEqual(merged.map(\.isBookmarked), [false, true, true])
        XCTAssertEqual(merged[1].title, "Saved page")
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

    private func createBookmark(url: String, title: String) {
        XCTAssertTrue(
            profile.places.createBookmark(
                parentGUID: BookmarkRoots.MobileFolderGUID,
                url: url,
                title: title,
                position: nil
            ).value.isSuccess
        )
    }

    private func matchURL(_ query: String) async -> String? {
        await withCheckedContinuation { continuation in
            profile.places.matchURL(query: query) { continuation.resume(returning: $0) }
        }
    }

    private func searchAwesomebar(_ query: String) async throws -> [Site] {
        try await withCheckedThrowingContinuation { continuation in
            profile.places.searchAwesomebar(query: query, bookmarkLimit: 20, historyLimit: 100) {
                continuation.resume(with: $0)
            }
        }
    }
}
