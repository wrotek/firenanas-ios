# Where things live

Desktop paths are relative to `~/dev/firefox`, iOS paths to the firefox-ios repository root. Checked against desktop commit 8f4b9076fe (2026-12-02). Add an area here after analysing it.

## Porting constraints

- iOS has no Gecko; WebKit renders pages. Anything that needs Gecko internals (privileged chrome JS, XPCOM, JSWindowActors, DevTools actors) has to be rebuilt on WKWebView APIs and injected scripts: built-in page scripts in `firefox-ios/Client/Frontend/UserContent/UserScripts/` (bundled by `npm run build`), native message handlers implementing `TabContentScript` (declared in `firefox-ios/Client/TabManagement/Tab.swift`) in `firefox-ios/Client/Frontend/TabContentsScripts/`, and the fork's personal userscripts in the same folder (`UserScriptManager.swift`, `PersonalScriptRuntime.js`).
- Page-level JS that only needs the DOM can often be reused nearly as is. iOS already ships desktop's form autofill modules in `firefox-ios/Client/Assets/CC_Script/` (`CC_Python_Update.py` downloads them; diff them against `~/dev/firefox` to see drift) and Readability through `@mozilla/readability` in `package.json`.
- Desktop prefs map to `profile.prefs` keys (`PrefsKeys` in `BrowserKit/Sources/Shared/Prefs.swift`) and Nimbus features (`firefox-ios/nimbus.fml.yaml`, `firefox-ios/nimbus-features/`). Fluent strings map to `firefox-ios/Shared/Strings.swift`. Both platforms use Glean (`firefox-ios/Client/Glean/probes/metrics.yaml`).
- The application-services Rust components (places, suggest, search, logins, sync, remote settings, nimbus, merino) are the same code everywhere; see SKILL.md.

## URL bar: autofill, suggestions, ranking

Desktop, `browser/components/urlbar/`:

- Docs in `docs/`: `overview.md`, `nontechnical-overview.md` (what each result type looks like), `ranking.md`, `preferences.md`, `lifetime.md`, `ProvidersManager.md`, `UrlbarMuxer.md`, `testing.md`, `debugging.md`.
- Input, inline autofill and type-through: `content/UrlbarInputBase.mjs` (`_on_input`, `_maybeAutofillPlaceholder`, `_autofillValue`) and `content/UrlbarShared.mjs` (`canAutofillURL`).
- Query lifecycle, delays, cancellation and chunked delivery: `UrlbarParentController.sys.mjs`, `UrlbarProvidersManager.sys.mjs`.
- One provider per result source, `UrlbarProvider*.sys.mjs`: `Autofill` (origins and URLs from `moz_origins` and `moz_places`), `Places` (history and bookmark text match), `InputHistory` (adaptive history: what the user picked for this input before), `SearchSuggestions`, `RecentSearches`, `OpenTabs`, `RemoteTabs`, `TopSites`, `HeuristicFallback`, `TabToSearch`, `QuickSuggest`, `Calculator`, `UnitConversion`, `SemanticHistorySearch`.
- Ordering and grouping: `UrlbarMuxerStandard.sys.mjs`. Defaults and tunables: `UrlbarPrefs.sys.mjs`. Tokens and restrict characters: `UrlbarTokenizer.sys.mjs`.
- Firefox Suggest: `QuickSuggest.sys.mjs`, `private/SuggestBackendRust.sys.mjs`, `private/*Suggestions.sys.mjs`, and the Rust in `third_party/application-services/components/suggest/`.
- Tests: `tests/unit/` (xpcshell, e.g. `test_autofill_*.js`, `test_dont_autofill_cases.js`, `test_frecency.js`), `tests/browser-autofill/`, `tests/quicksuggest/`.

Desktop history storage, `toolkit/components/places/`: schema in `nsPlacesTables.h`, `nsPlacesIndexes.h` and `nsPlacesTriggers.h`; the `autocomplete_match` SQL function and `CalculateFrecencyFunction` in `SQLFunctions.cpp`; frecency recalculation and `origin_frecency_threshold` (which gates origin autofill) in `PlacesFrecencyRecalculator.sys.mjs`.

Rust Places, which iOS and Android call: `third_party/application-services/components/places/src/api/matcher.rs` (`match_url`, `search_frecent`), `src/match_impl.rs`, `src/ffi.rs`, `src/places.udl`.

Android, `mobile/android/`:

- `android-components/components/browser/storage-sync/src/main/java/mozilla/components/browser/storage/sync/PlacesHistoryStorage.kt`: `getAutocompleteSuggestion` calls `matchUrl`.
- `android-components/components/feature/toolbar/src/main/java/mozilla/components/feature/toolbar/ToolbarAutocompleteFeature.kt`: the first autocomplete provider with a result wins.
- `android-components/components/feature/awesomebar/src/main/java/mozilla/components/feature/awesomebar/provider/`: suggestion providers (history, bookmarks, search, session, clipboard, trending).
- `android-components/components/browser/domains/`: the built-in domain list used for autocomplete.
- `fenix/app/src/main/java/org/mozilla/fenix/search/`: Fenix's search screen.

iOS:

- `BrowserKit/Sources/ToolbarKit/AddressToolbar/LocationView/LocationTextField.swift`: inline autofill and type-through.
- `firefox-ios/Client/Frontend/Browser/SearchLoader.swift`: completion plus the history and bookmark search.
- `firefox-ios/Client/Frontend/Browser/Search/`: `SearchViewModel.swift`, `SearchViewController.swift`, section order in `SearchListSection.swift`.
- `firefox-ios/Storage/Rust/RustPlaces.swift`, `firefox-ios/Storage/Rust/RustFirefoxSuggest.swift`.

## Search engines and search suggestions

- Desktop: `toolkit/components/search/` (`SearchService.sys.mjs`, `SearchEngineSelector.sys.mjs`, `SearchSuggestionController.sys.mjs`, `OpenSearchEngine.sys.mjs`; docs in `docs/`), the search bar UI in `browser/components/search/`, and the engine configuration served by Remote Settings (`services/settings/`).
- iOS: `firefox-ios/Client/Frontend/Browser/SearchEngines/` (`SearchEnginesManager.swift`, `OpenSearchEngine.swift`, `RecentSearchProvider.swift`, `TrendingSearchClient.swift`) and `firefox-ios/Client/Application/RemoteSettings/Application Services/ASSearchEngineSelector.swift`, which uses the Rust `search` component.

## Developer tools

Desktop, `devtools/`:

- Docs: `docs/contributor/architecture-overview.md` first, then `docs/contributor/backend/` and `docs/contributor/frontend/`. User-facing behaviour is in `docs/user/`.
- One UI panel per folder in `client/`: `webconsole`, `inspector`, `netmonitor` (HAR export in `netmonitor/src/har/`), `debugger`, `styleeditor`, `storage`, `responsive`, `application`, `accessibility`, `jsonview` (JSON viewer), `performance-new`, `memory`, `dom`.
- Back end: actors in `server/actors/` (`webconsole/`, `inspector/`, `network-monitor/`, `resources/`, `watcher/`, `targets/`) run next to the page and talk to the panels over the Remote Debugging Protocol. Shared code is in `shared/`. View source is in `toolkit/components/viewsource/`.

iOS: tabs set `webView.isInspectable = true` (`firefox-ios/Client/TabManagement/Tab.swift`), so Safari's Web Inspector on a Mac already works. There are no actors to reuse; an in-app tool has to gather data with injected page scripts and show it in native UI. Self-contained JS front ends such as `jsonview` are the most portable parts.

## Other areas

| Area | Desktop | iOS |
|---|---|---|
| Reader view | `toolkit/components/reader/` (`ReaderMode.sys.mjs`, `readability/`) | `firefox-ios/Client/Frontend/Reader/`, `firefox-ios/Client/Frontend/UserContent/UserScripts/MainFrame/AtDocumentStart/ReaderMode.js` |
| Translations | `toolkit/components/translations/`, `browser/components/translations/` | `firefox-ios/Client/Frontend/Translations/` |
| Form autofill (addresses, cards) | `toolkit/components/formautofill/` | `firefox-ios/Client/Assets/CC_Script/`, `firefox-ios/Client/Frontend/Autofill/`, `firefox-ios/Client/Frontend/TabContentsScripts/FormAutofillHelper/` |
| Passwords | `toolkit/components/passwordmgr/` | Rust `logins`: `firefox-ios/Storage/Rust/RustLogins.swift`, `firefox-ios/Client/Frontend/TabContentsScripts/LoginsHelper.swift` |
| Tabs, session restore | `browser/components/tabbrowser/`, `browser/components/sessionstore/` | `firefox-ios/Client/TabManagement/`, `BrowserKit/Sources/TabDataStore/` |
| Find in page | `toolkit/modules/Finder.sys.mjs` | `firefox-ios/Client/Frontend/TabContentsScripts/FindInPageHelper.swift`, `firefox-ios/Client/Frontend/Browser/FindInPageBar.swift` |
| Downloads | `browser/components/downloads/` | `firefox-ios/Client/Frontend/Browser/DownloadHelper/` |
| Tracking protection | `toolkit/components/antitracking/`, `toolkit/components/url-classifier/` | `firefox-ios/Client/ContentBlocker/` (WebKit content rule lists) |
| Summaries, local AI | `browser/components/genai/`, `toolkit/components/ml/` | `firefox-ios/Client/Frontend/Summarizer/` |
| Remote Settings | `services/settings/` | Rust `remote_settings`: `firefox-ios/Client/Application/RemoteSettings/` |
| Experiments | `toolkit/components/nimbus/` | `firefox-ios/nimbus.fml.yaml`, `firefox-ios/nimbus-features/` |
| Sync | `services/sync/` | Rust `sync15` and `sync_manager`: `firefox-ios/Providers/RustSyncManager.swift` |
