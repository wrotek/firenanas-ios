---
name: firefox-desktop-analysis
description: Study how desktop Firefox (or Android Firefox, which lives in the same tree) implements a feature, using the clone at ~/dev/firefox, to design, port or debug the same thing in this iOS fork. Use when asked how desktop Firefox does something, to compare iOS behaviour with desktop, or before building an iOS feature desktop already has, such as URL bar autofill and suggestion ranking, history and frecency, search suggestions, Firefox Suggest, developer tools, reader view, translations or form autofill.
---

# Analysing desktop Firefox for the iOS fork

Answer "how does desktop do X, and what should iOS do" with evidence from a pinned desktop commit, map it onto the iOS code, and end with a plan in `docs-ai/plans/`. Worked example: `docs-ai/plans/2026-12-03-url-bar-suggestion-latency.md` (iOS pipeline, measurements, desktop reference, plan, tests).

## The clone

`~/dev/firefox` is a full clone of `github.com/mozilla-firefox/firefox` (`main`, full history, about 494k files). The host sees it at `~/dev-mac/firefox`.

- Run `.claude/skills/firefox-desktop-analysis/scripts/reference-status.sh` first. It prints the commit to cite, checks that the checkout is complete and unmodified, and compares the application-services versions of desktop and iOS.
- Keep the clone read-only. Don't edit it, don't run `./mach` (bootstrap and builds download toolchains and need far more disk than the VM has), and don't run git in it from the VM and the host at once.
- If the checkout is weeks old, offer the user `git -C ~/dev/firefox pull --ff-only` instead of pulling unasked; it is a large fetch.
- Mozilla's agent notes (`~/dev/firefox/AGENTS.md`, `browser/AGENTS.md`, `toolkit/AGENTS.md`) assume a bootstrapped Firefox setup with `searchfox-cli` and their `moz` MCP server, which this machine doesn't have. Their main warning holds: never search the whole tree.

## Workflow

1. Pin down the iOS side first: the goal or symptom, the iOS code path with `file:line`, and a measurement when the question is about speed. For Rust-backed features, measure with a throwaway XCTest against the real component and synthetic data, as in the worked example, and don't commit it.
2. Write 4–8 concrete questions. Typical ones: what triggers the work; timing constants and the prefs behind them, with default values; the data source and query (SQL, indexes, limits); concurrency and cancellation; ordering and ranking; edge cases (IME, paste, deletion, undo, private browsing); how the UI avoids flicker; which tests pin the behaviour.
3. Find the starting files and docs in `references/desktop-map.md`. Read a component's docs before its code.
4. Delegate the reading to one background `general-purpose` agent (template below); `Explore` only locates code and doesn't read deeply enough to explain behaviour. Work on the iOS side meanwhile, and send follow-up questions to the same agent with SendMessage; it keeps its context.
5. Open the cited lines the design will rest on yourself. Agents report guesses as confidently as facts.
6. Check the mobile siblings. Android (`mobile/android/`) uses the same application-services Rust components as iOS, so it is often the closest reference: its history autocomplete calls `matchUrl`, the same call this fork's URL bar now uses. Desktop's own history is the C++/JS Places in `toolkit/components/places/`, not the Rust one iOS uses.
7. Map each desktop mechanism to iOS: the iOS file, whether the mechanism exists there, is missing, or can't be ported (needs Gecko), and the layer that changes: BrowserKit UI, Client feature code, Storage wrappers, or the Rust component (upstream work).
8. Write the plan (format below), then implement following `AGENTS.md`. Turn desktop's test cases into iOS unit tests where they apply.

## Searching

- Always scope searches to a directory: `rg -n 'pattern' ~/dev/firefox/browser/components/urlbar -g '*.sys.mjs'`.
- Find a file by name: `git -C ~/dev/firefox ls-files '*/UrlbarProviderAutofill.sys.mjs'`. Module URLs such as `resource:///modules/UrlbarUtils.sys.mjs` and `resource://gre/modules/PlacesUtils.sys.mjs` resolve to the file of the same name.
- Read files with the Read tool so you have line numbers to cite.
- Prefs: `UrlbarPrefs.get("delay")` reads `browser.urlbar.delay`. Defaults are in the component's prefs module (such as `UrlbarPrefs.sys.mjs`), `browser/app/profile/firefox.js`, `modules/libpref/init/all.js` and `modules/libpref/init/StaticPrefList.yaml`. Release can differ from Nightly (`#ifdef NIGHTLY_BUILD`, `@IS_NIGHTLY_BUILD@`), and Nimbus experiments can override prefs (`setPref` in `toolkit/components/nimbus/FeatureManifest.yaml`).
- From a visible UI label to code: search the English text in `browser/locales/en-US/` or `toolkit/locales/en-US/` (`.ftl`), then the string ID.
- C++ services are declared in `.idl` files and implemented in the same component; `components.conf` maps contract IDs to classes.
- Rationale: `git -C ~/dev/firefox log --format='%h %cd %s' --date=short -- <path>` is instant; `git log -S'<text>' -- <file>` takes about 15 s per file, so never run it without a path. Commit subjects start with `Bug NNNNNNN`; most bugs are public at `https://bugzilla.mozilla.org/show_bug.cgi?id=NNNNNNN` (read them with the web-fetch agent).
- For C++ cross-references that text search handles badly (callers, overrides), fetch `https://searchfox.org/firefox-main/search?q=<term>&path=<path>` with the web-fetch agent.

## application-services (Rust shared with iOS)

- iOS ships the prebuilt `MozillaRustComponents` package. Its version is in `MozillaRustComponents/Package.swift`, its Swift API in `MozillaRustComponents/Sources/MozillaRustComponentsWrapper/Generated/` (`places.swift`, `suggest.swift`, `search.swift`, `logins.swift`, …), and the iOS wrappers in `firefox-ios/Storage/Rust/` and `firefox-ios/Providers/`.
- Desktop vendors the source in `~/dev/firefox/third_party/application-services/`. Each component declares its API in `components/<name>/src/<name>.udl` and `ffi.rs`. For example, iOS's `matchUrl` and `queryAutocomplete` run `match_url` and `search_frecent` in `components/places/src/api/matcher.rs`.
- The two versions can be days or weeks apart. `reference-status.sh` names the desktop commit whose snapshot is closest before the iOS build; read the Rust at that commit when the difference matters.

## Agent prompt template

```
I'm working on <the iOS goal or symptom, one or two sentences>. I need facts about how desktop Firefox does it, as a reference design. Read-only research; don't modify anything.
Source: ~/dev/firefox at <commit>. Start in <paths from the map> and read <docs> first. Always search within narrow paths; the tree has about 494k files.
Answer each question with the file path and line, the function name, and the actual constant or pref value:
1. …
Report in under ~450 words as a numbered list matching the questions. Say explicitly what is uncertain or unverified.
```

## Plan format

`docs-ai/plans/YYYY-MM-DD-<topic>.md`, with each Markdown paragraph on one line:

- Status: what is implemented, and in which commits.
- Current iOS pipeline: numbered steps with `file:line`, then the problems.
- Measurements, for speed questions: method, data size, medians.
- Desktop reference: "From `~/dev/firefox` at `<commit>`", then each mechanism with its path, line, function name and constants.
- Plan: steps ordered by user-visible impact, plus what isn't worth doing and why.
- Testing: unit tests, including cases taken from desktop's tests, and the manual check on the iPad.

Cite function and pref names next to line numbers. Names survive a pull; line numbers don't.
