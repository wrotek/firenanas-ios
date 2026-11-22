# Userscript architecture

Settings → General → Userscripts opens the native library and editor. A save validates the metadata and JavaScript function body, compiles WebKit registrations, writes a versioned JSON archive atomically in Application Support/Userscripts, then publishes the new registrations. Stable UUIDs identify scripts across edits. Load errors prevent a corrupt or newer archive from being overwritten.

Tab creation and built-in script refreshes flow through Client's UserScriptManager. It appends personal registrations after restoring the built-in scripts and tracks normal web views weakly so library edits can rebuild registrations before a subsequent navigation. Reload an open page to apply edits. Document-start and document-end map to WebKit injection times. Idle schedules a zero-delay timer from document-end. Restoring an existing document from the back-forward cache preserves that document's state.

PersonalScriptMetadata translates patterns to regular expressions. Each frame evaluates the URL guard in the target world before invoking the source. A named content world belongs to a single script UUID. Page-world execution is an explicit editor option. In the script editor, enable **Allow in Private Tabs**, save, and reload the private page. Each private web view gets only opted-in registrations and has its own in-memory GM values.

The asynchronous native storage operations use separate WebKit reply handlers scoped to the script's world. The four storage operations share one JSON dictionary per script UUID. Writes occur serially on the main actor. See SECURITY.md and KNOWN_LIMITATIONS.md for boundaries and remaining work.

The expanded browser site menu opens a matching-script list. It uses the same editor, and exposes reload, manual execution and command invocation for the current normal tab. A long press on an HTTPS .user.js link opens installation review. Both file and network imports open disabled drafts. The editor fetches and caches explicitly approved dependencies, validates combined source, and requires save before installing the draft.

Archive version 2 reads version 1. Optional update, dependency, rollback and URL-change fields acquire defaults when loading older scripts. The next successful save writes the current schema. Network requests use Network.framework with an explicitly verified TLS hostname and validated public IPv4 endpoint. The client implements a bounded subset of HTTP/1.0. The standalone PersonalScriptRuntime.js resource supplies JS compatibility functions, matching, SPA reevaluation and main-frame menu command lookup.

Per-site switches override the global enabled state for an exact hostname. Changing the global switch clears those overrides. Both the document runtime and the native bridge enforce the effective site state. On an already loaded page, reload to apply changes to its JavaScript and DOM.

The simulator test suite reads test-fixtures/userscripts-lifecycle.html into a simulated HTTPS request. For manual frame testing, serve the test-fixtures directory on a trusted LAN host, open userscripts-lifecycle.html through that host's HTTP address, and scope the test script to that host. The page exposes a route change and a button that creates a child document. Firefox's internal loopback host is excluded.

## Upstream integration points

Paths in this table are relative to firefox-ios/Client unless otherwise indicated.

| Component | Files and change |
| --- | --- |
| Tab lifecycle | TabManagement/Tab.swift supplies the private-tab policy and installs registrations before session restoration. Frontend/TabContentsScripts/UserScriptManager.swift rebuilds existing and personal registrations together and supports per-tab suspension. |
| Settings | Frontend/Settings/Main/AppSettingsTableViewController.swift adds the Userscripts row in General. |
| Site menu | Frontend/Browser/MainMenu/MainMenuConfigurationUtility.swift adds the site action. MainMenuCoordinator.swift routes it. Redux/MenuNavigationDestination.swift and Redux/MainMenuMiddleware.swift recognize the destination. Redux/MainMenuState.swift and Frontend/Browser/Tabs/Middleware/TabManagerMiddleware.swift carry private-tab state. |
| Presentation | Coordinators/Browser/BrowserCoordinator.swift presents site controls and opens approved tabs. Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift adds review to the HTTPS .user.js link context menu. |
| Signing and target membership | Configuration/Common.xcconfig, Configuration/Fennec.xcconfig, the Fennec app, credential-provider and shared extension entitlement files, and Client.xcodeproj/project.pbxproj derive Debug signing values from local settings. The project also includes the Swift sources, standalone JavaScript resource and tests. |
| Test support | MockMainMenuCoordinatorDelegate.swift implements the new destination. CookiePersistenceTests.swift locates the login-state text inside WebKit's combined accessibility label on the iPad simulator. |
