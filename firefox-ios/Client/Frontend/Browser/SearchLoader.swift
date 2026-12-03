// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Shared
import Storage
import Glean
import Common
import MozillaAppServices

private let URLBeforePathRegex = try? NSRegularExpression(pattern: "^https?://([^/]+)/", options: [])

/// The Places lookups `SearchLoader` runs, so tests can substitute them.
protocol SearchLoaderPlaces: AnyObject, Sendable {
    func matchURL(query: String, completion: @escaping @Sendable (String?) -> Void)
    func searchBookmarks(query: String, limit: UInt) -> Deferred<Maybe<[BookmarkItemData]>>
    func queryAutocomplete(matchingSearchQuery filter: String, limit: Int) -> Deferred<Maybe<[SearchResult]>>
    func interruptReader()
}

extension RustPlaces: SearchLoaderPlaces {}

/**
 * Shared data source for the SearchViewController and the URLBar domain completion.
 * The completion comes from an indexed lookup of visited origins as soon as the query changes, and falls back
 * to the bookmark and history results, which are searched once typing pauses.
 */
/// FIXME: FXIOS-14129 SearchLoader is not thread safe
final class SearchLoader: Loader<Cursor<Site>, SearchViewModel>, @unchecked Sendable {
    private let places: SearchLoaderPlaces
    private let autocompleteView: Autocompletable
    private let historySearchDelay: TimeInterval
    private let logger: Logger

    private var skipNextAutocomplete = false
    private var queryGeneration = 0
    private var completedGeneration: Int?

    /// - Parameter historySearchDelay: How long the query has to stay unchanged before bookmarks and history
    ///   are searched. The history search scans all of history; the inline completion does not wait for it.
    init(
        places: SearchLoaderPlaces,
        autocompleteView: Autocompletable,
        historySearchDelay: TimeInterval = 0.05,
        logger: Logger = DefaultLogger.shared
    ) {
        self.places = places
        self.autocompleteView = autocompleteView
        self.historySearchDelay = historySearchDelay
        self.logger = logger

        super.init()
    }

    fileprivate func getBookmarksAsSites(
        matchingSearchQuery query: String,
        limit: UInt,
        completionHandler: @escaping (@Sendable ([Site]) -> Void)
    ) {
        places.searchBookmarks(query: query, limit: limit).upon { result in
            guard let bookmarkItems = result.successValue else {
                completionHandler([])
                return
            }

            let sites = bookmarkItems.map({ Site.createBasicSite(url: $0.url, title: $0.title, isBookmarked: true) })
            completionHandler(sites)
        }
    }

    private func getHistoryAsSites(
        matchingSearchQuery query: String,
        limit: Int,
        completionHandler: @escaping (@Sendable ([Site]) -> Void)
    ) {
        places.interruptReader()
        places.queryAutocomplete(matchingSearchQuery: query, limit: limit).upon { [logger] result in
            guard let historyItems = result.successValue else {
                logger.log(
                    "Error searching history",
                    level: .warning,
                    category: .sync,
                    description: result.failureValue?.localizedDescription ?? "Unknown error searching history"
                )
                completionHandler([])
                return
            }
            let sites = historyItems.sorted {
                // Sort descending by frecency score
                $0.frecency > $1.frecency
            }.map({
                return Site.createBasicSite(url: $0.url, title: $0.title )
            }).uniqued()
            completionHandler(sites)
        }
    }

    @MainActor
    var query = "" {
        didSet {
            queryGeneration += 1
            let generation = queryGeneration
            // Only complete while the query grows, so deleting characters does not bring the completion back.
            let shouldAutocomplete = oldValue.count < query.count && !skipNextAutocomplete
            skipNextAutocomplete = false

            if query.isEmpty {
                load(Cursor(status: .success, msg: "Empty query"))
                return
            }

            if shouldAutocomplete {
                completeFromMatchingURL(generation: generation)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + historySearchDelay) { [weak self] in
                guard let self, generation == queryGeneration else { return }
                searchBookmarksAndHistory(generation: generation, shouldAutocomplete: shouldAutocomplete)
            }
        }
    }

    @MainActor
    private func completeFromMatchingURL(generation: Int) {
        places.matchURL(query: query) { [weak self] url in
            ensureMainThread {
                guard let self, generation == self.queryGeneration,
                      let url, let completion = self.completionForURL(url) else { return }
                self.completedGeneration = generation
                self.autocompleteView.setAutocompleteSuggestion(completion)
            }
        }
    }

    @MainActor
    private func searchBookmarksAndHistory(generation: Int, shouldAutocomplete: Bool) {
        let timerid = GleanMetrics.Awesomebar.queryTime.start()
        let query = self.query
        getBookmarksAsSites(matchingSearchQuery: query, limit: 5) { [weak self] bookmarks in
            ensureMainThread {
                guard let self, generation == self.queryGeneration else {
                    GleanMetrics.Awesomebar.queryTime.cancel(timerid)
                    return
                }
                self.getHistoryAsSites(matchingSearchQuery: query, limit: 100) { history in
                    ensureMainThread {
                        guard generation == self.queryGeneration else {
                            GleanMetrics.Awesomebar.queryTime.cancel(timerid)
                            return
                        }
                        self.loadResults(bookmarks + history, generation: generation, shouldAutocomplete: shouldAutocomplete)
                        GleanMetrics.Awesomebar.queryTime.stopAndAccumulate(timerid)
                    }
                }
            }
        }
    }

    @MainActor
    private func loadResults(_ sites: [Site], generation: Int, shouldAutocomplete: Bool) {
        load(ArrayCursor(data: sites))

        // Fall back to matching domain labels, e.g. "wiki" in "en.wikipedia.org",
        // when no visited origin starts with the query.
        guard shouldAutocomplete, completedGeneration != generation else { return }
        for site in sites {
            if let completion = completionForURL(site.url) {
                autocompleteView.setAutocompleteSuggestion(completion)
                return
            }
        }
    }

    @MainActor
    func setQueryWithoutAutocomplete(_ query: String) {
        skipNextAutocomplete = true
        self.query = query
    }

    @MainActor
    fileprivate func completionForURL(_ url: String) -> String? {
        // Extract the pre-path substring from the URL. This should be more efficient than parsing via
        // NSURL since we need to only look at the beginning of the string.
        // Note that we won't match non-HTTP(S) URLs.
        guard let match = URLBeforePathRegex?.firstMatch(
            in: url,
            options: [],
            range: NSRange(location: 0, length: url.count))
        else { return nil }

        // If the pre-path component (including the scheme) starts with the query, just use it as is.
        var prePathURL = (url as NSString).substring(with: match.range(at: 0))
        if prePathURL.hasPrefix(query) {
            // Trailing slashes in the autocompleteTextField cause issues with Swipe keyboard. Bug 1194714
            if prePathURL.hasSuffix("/") {
                prePathURL.remove(at: prePathURL.index(before: prePathURL.endIndex))
            }
            return prePathURL
        }

        // Otherwise, find and use any matching domain.
        // To simplify the search, prepend a ".", and search the string for ".query".
        // For example, for http://en.m.wikipedia.org, domainWithDotPrefix will be ".en.m.wikipedia.org".
        // This allows us to use the "." as a separator, so we can match "en", "m", "wikipedia", and "org",
        let domain = (url as NSString).substring(with: match.range(at: 1))
        return completionForDomain(domain)
    }

    @MainActor
    fileprivate func completionForDomain(_ domain: String) -> String? {
        let domainWithDotPrefix = ".\(domain)"
        if let range = domainWithDotPrefix.range(of: ".\(query)", options: .caseInsensitive, range: nil, locale: nil) {
            // We don't actually want to match the top-level domain ("com", "org", etc.) by itself, so
            // so make sure the result includes at least one ".".
            let matchedDomain = String(domainWithDotPrefix[domainWithDotPrefix.index(range.lowerBound, offsetBy: 1)...])
            if matchedDomain.contains(".") {
                return matchedDomain
            }
        }

        return nil
    }
}
