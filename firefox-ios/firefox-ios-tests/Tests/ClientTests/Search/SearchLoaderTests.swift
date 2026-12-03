// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import MozillaAppServices
import Shared
import Storage
import XCTest

@testable import Client

@MainActor
final class SearchLoaderTests: XCTestCase {
    private var places: MockSearchLoaderPlaces!
    private var autocompleteView: MockAutocompletable!
    private var searchDelegate: MockSearchDelegate?
    private var listener: SearchViewModel?

    override func setUp() async throws {
        try await super.setUp()
        places = MockSearchLoaderPlaces()
        autocompleteView = MockAutocompletable()
    }

    override func tearDown() async throws {
        DependencyHelperMock().reset()
        places = nil
        autocompleteView = nil
        searchDelegate = nil
        listener = nil
        try await super.tearDown()
    }

    func testQuery_completesFromMatchingURLWithoutWaitingForHistory() {
        places.matchingURLs = ["too": "https://tools.percona.com/"]
        let subject = createSubject(historySearchDelay: 60)
        let completed = expectation(description: "Completion is shown")
        autocompleteView.onSuggestion = { completed.fulfill() }

        subject.query = "too"

        wait(for: [completed], timeout: 1)
        XCTAssertEqual(autocompleteView.suggestions, ["tools.percona.com"])
        XCTAssertTrue(places.historyQueries.isEmpty)
    }

    func testQuery_withSchemeTyped_keepsSchemeInCompletion() {
        places.matchingURLs = ["https://to": "https://tools.percona.com/"]
        let subject = createSubject(historySearchDelay: 60)
        let completed = expectation(description: "Completion is shown")
        autocompleteView.onSuggestion = { completed.fulfill() }

        subject.query = "https://to"

        wait(for: [completed], timeout: 1)
        XCTAssertEqual(autocompleteView.suggestions, ["https://tools.percona.com"])
    }

    func testQuery_withoutMatchingURL_completesFromHistoryDomain() {
        places.history = [SearchResult(url: "https://en.wikipedia.org/wiki/Cat", title: "Cat", frecency: 100)]
        let subject = createSubject()
        let completed = expectation(description: "Completion is shown")
        autocompleteView.onSuggestion = { completed.fulfill() }

        subject.query = "wiki"

        wait(for: [completed], timeout: 1)
        XCTAssertEqual(autocompleteView.suggestions, ["wikipedia.org"])
    }

    func testQuery_withMatchingURL_doesNotCompleteAgainFromHistory() {
        places.matchingURLs = ["too": "https://tools.percona.com/"]
        places.history = [SearchResult(url: "https://toolbox.example.com/", title: "Toolbox", frecency: 100)]
        let subject = createSubject()
        let loaded = expectResultsLoaded(by: subject)

        subject.query = "too"

        wait(for: [loaded], timeout: 1)
        XCTAssertEqual(autocompleteView.suggestions, ["tools.percona.com"])
    }

    func testQuery_ignoresMatchingURLForOutdatedQuery() {
        places.holdsMatchURLCompletions = true
        let subject = createSubject(historySearchDelay: 60)
        subject.query = "to"
        subject.query = "too"

        places.completeMatchURL(for: "to", with: "https://tormer.com/")
        places.completeMatchURL(for: "too", with: "https://tools.percona.com/")

        XCTAssertEqual(autocompleteView.suggestions, ["tools.percona.com"])
    }

    func testQuery_typedQuickly_searchesHistoryOnlyForLatestQuery() {
        let subject = createSubject()
        let searched = expectation(description: "History is searched")
        places.onHistoryQuery = { searched.fulfill() }

        subject.query = "t"
        subject.query = "to"
        subject.query = "too"

        wait(for: [searched], timeout: 1)
        XCTAssertEqual(places.historyQueries, ["too"])
    }

    func testQuery_whenShrinking_doesNotComplete() {
        let subject = createSubject(historySearchDelay: 60)
        subject.query = "too"

        subject.query = "to"

        XCTAssertEqual(places.matchURLQueries, ["too"])
    }

    func testSetQueryWithoutAutocomplete_doesNotComplete() {
        let subject = createSubject(historySearchDelay: 60)

        subject.setQueryWithoutAutocomplete("too")

        XCTAssertTrue(places.matchURLQueries.isEmpty)
    }

    func testQuery_loadsBookmarksThenHistoryIntoListener() {
        places.bookmarks = [
            BookmarkItemData(
                guid: "bookmark",
                dateAdded: 0,
                lastModified: 0,
                parentGUID: "parent",
                position: 0,
                url: "https://tools.percona.com/bookmark",
                title: "Bookmark"
            )
        ]
        places.history = [SearchResult(url: "https://tools.percona.com/", title: "Percona Tools", frecency: 100)]
        let subject = createSubject()
        let loaded = expectResultsLoaded(by: subject)

        subject.query = "too"

        wait(for: [loaded], timeout: 1)
        XCTAssertEqual(
            searchDelegate?.searchData.asArray().map(\.url),
            ["https://tools.percona.com/bookmark", "https://tools.percona.com/"]
        )
    }

    private func createSubject(historySearchDelay: TimeInterval = 0) -> SearchLoader {
        return SearchLoader(
            places: places,
            autocompleteView: autocompleteView,
            historySearchDelay: historySearchDelay
        )
    }

    /// Attaches a search view model to `subject` and returns an expectation fulfilled when it reloads its results.
    private func expectResultsLoaded(by subject: SearchLoader) -> XCTestExpectation {
        let profile = makeProfile(firefoxSuggest: MockRustFirefoxSuggest())
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile)
        let searchDelegate = MockSearchDelegate()
        let listener = SearchViewModel(
            isPrivate: false,
            isBottomSearchBar: false,
            profile: profile,
            model: SearchEnginesManager(
                prefs: profile.prefs,
                files: profile.files,
                engineProvider: MockSearchEngineProvider()
            ),
            tabManager: MockTabManager(),
            trendingSearchClient: MockTrendingSearchClient(),
            recentSearchProvider: MockRecentSearchProvider()
        )
        listener.delegate = searchDelegate
        subject.addListener(listener)
        self.searchDelegate = searchDelegate
        self.listener = listener

        let loaded = expectation(description: "Results are loaded")
        searchDelegate.didReloadTableViewCalled = { loaded.fulfill() }
        return loaded
    }
}

private final class MockSearchLoaderPlaces: SearchLoaderPlaces, @unchecked Sendable {
    var matchingURLs: [String: String] = [:]
    var bookmarks: [BookmarkItemData] = []
    var history: [SearchResult] = []
    var holdsMatchURLCompletions = false
    var onHistoryQuery: (() -> Void)?
    private(set) var matchURLQueries: [String] = []
    private(set) var historyQueries: [String] = []
    private var heldMatchURLCompletions: [String: @Sendable (String?) -> Void] = [:]

    func matchURL(query: String, completion: @escaping @Sendable (String?) -> Void) {
        matchURLQueries.append(query)
        if holdsMatchURLCompletions {
            heldMatchURLCompletions[query] = completion
        } else {
            completion(matchingURLs[query])
        }
    }

    func completeMatchURL(for query: String, with url: String?) {
        heldMatchURLCompletions.removeValue(forKey: query)?(url)
    }

    func searchBookmarks(query: String, limit: UInt) -> Deferred<Maybe<[BookmarkItemData]>> {
        return deferMaybe(bookmarks)
    }

    func queryAutocomplete(matchingSearchQuery filter: String, limit: Int) -> Deferred<Maybe<[SearchResult]>> {
        historyQueries.append(filter)
        onHistoryQuery?()
        return deferMaybe(history)
    }

    func interruptReader() {}
}

private final class MockAutocompletable: UIView, Autocompletable {
    var suggestions: [String?] = []
    var onSuggestion: (() -> Void)?

    func setAutocompleteSuggestion(_ suggestion: String?) {
        suggestions.append(suggestion)
        onSuggestion?()
    }
}
