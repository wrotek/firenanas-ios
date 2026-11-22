# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

@AGENTS.md

## Setup

- `sh ./bootstrap.sh` (Firefox, default) / `sh ./bootstrap.sh focus` — installs the SwiftLint version pinned in `.swiftlint-version` into `.tools/swiftlint/<ver>/` (never use Homebrew swiftlint), downloads Nimbus FML scripts into `firefox-ios/bin/`, copies `.githooks/*` into `.git/hooks` (pre-push runs `swiftlint --strict`), and runs `npm install && npm run build`. The `bootstrap` skill does the same via the `fxios` CLI (`brew tap mozilla-mobile/fxios`).
- The Xcode version the project expects is in the root `README.md` badges; first build asks to trust the `ModifiedCopy` macro (`-skipMacroValidation` on the command line). SPM problems: File → Packages → Reset Package Caches.

## Build & test from the command line

```bash
# Build the dev app (scheme Fennec) for a simulator
xcodebuild build -project firefox-ios/Client.xcodeproj -scheme Fennec \
  -destination 'platform=iOS Simulator,name=<device>' -skipMacroValidation -skipPackagePluginValidation

# Single unit test (use -testPlan Smoketest and XCUITests/<Class>/<method> for UI tests)
xcodebuild test -project firefox-ios/Client.xcodeproj -scheme Fennec -testPlan UnitTest \
  -destination 'platform=iOS Simulator,name=<device>' -skipMacroValidation \
  -only-testing:ClientTests/<TestClass>/<testMethod>

# BrowserKit package tests (UIKit-dependent kits need xcodebuild with an iOS destination)
cd BrowserKit && swift test --filter ReduxTests
```

When an Xcode MCP server (`.mcp.json` → `xcode`) is connected, prefer its `BuildProject` / test tools over raw `xcodebuild`.

Test plans live in `firefox-ios/firefox-ios-tests/Tests/*.xctestplan`: `UnitTest` (ClientTests + all BrowserKit test targets), `Smoketest`, `FullFunctionalTestPlan`, `AccessibilityTestPlan`, `PerformanceTestPlan`, `SyncIntegrationTestPlan`, `ExperimentIntegrationTests`. Mocks are `Mock*.swift`, shared ones in `Tests/ClientTests/Mocks/`; Redux tests use `MockStoreForMiddleware` and `StoreTestUtility`.

Schemes: `Fennec` (developer channel, bundle `org.mozilla.ios.Fennec`, debug settings bundle) is the one to develop with; `Firefox`/`FirefoxBeta`/`FirefoxStaging` are release channels. Per-channel settings are in `firefox-ios/Client/Configuration/*.xcconfig`; channel code paths use `-DMOZ_CHANNEL_<channel>`.

## Architecture

Architectural decisions are recorded in `adr/` — read the relevant ADR before changing Redux, navigation, feature flags, or logging.

- **BrowserKit** (`BrowserKit/Package.swift`) is the local SPM package of shared modules: `Common` (Logger, Theming, DI, `WindowUUID`), `Shared` (prefs, `AppInfo`), `Redux`, `WebEngine` (engine abstraction over WKWebView; only partially adopted by Client, fully by `SampleBrowser/`), `ToolbarKit`, `MenuKit`, `ComponentLibrary`, `TabDataStore`, `SiteImageView`, plus feature kits. Prefer putting new reusable code here.
- **Redux** (ADR 0003/0004/0011–0013): global `store` in `firefox-ios/Client/Redux/GlobalState/AppState.swift` with a `middlewares` array. Screens register as a case of `AppComponent` and are added/removed via `ComponentAction`; per-screen states conform to `ScreenState` and are scoped by `windowUUID`. Feature Redux code sits next to the feature (`Client/Frontend/*/Redux`). Rules: states are `@Copyable` (`import ModifiedCopy`) and reducers return `state.copy(...)`; a state has exactly `init(appState:uuid:)`, `init(windowUUID:)` and the memberwise init, no default args; `defaultState(from:)` rebuilds via memberwise init (never `return state`), resetting transient fields (`resetTransientState()`). New actions are enums ending in `Action`, present-tense case names, all associated values labelled, >3 values → a `*Payload` struct.
- **Navigation** (ADR 0002/0005): coordinators in `firefox-ios/Client/Coordinators/` — `SceneCoordinator` per scene → `BrowserCoordinator` → child coordinators; `Router` wraps `UINavigationController`; deeplinks via `Route`/`RouteBuilder`. Redux-driven navigation dispatches `NavigationBrowserAction` with a `NavigationDestination`, which BVC hands to the coordinators.
- **Multi-window**: iPad supports multiple windows; most managers (`TabManager`, theme, Redux state) are keyed by `WindowUUID`. Don't introduce single-window assumptions.
- **Tabs**: `firefox-ios/Client/TabManagement/` — one `TabManagerImplementation` per window; `Tab` owns a `TabWebView` (WKWebView subclass).
- **Feature flags / Nimbus** (ADR 0009): `firefox-ios/nimbus.fml.yaml` includes per-feature `nimbus-features/*.yaml`; a build phase generates `Client/Generated/FxNimbus.swift`. To add a flag: feature yaml + include → case in `FeatureFlagID` (+ `debugKey` for a debug-menu override) → mapping in `Client/Nimbus/NimbusFeatureFlagLayer.swift` (`checkNimbusConfigFor`). Code checks flags through `FeatureFlaggable` / `featureFlagsProvider.isEnabled(.x)`.
- **Rust components**: `MozillaRustComponents/` is a local SPM package wrapping prebuilt application-services xcframeworks (pinned url/checksum). Use `use_local_as.sh` / `rust_components_local.sh` to point at a local application-services checkout.
- **User scripts**: JS injected into WKWebView lives in `firefox-ios/Client/Frontend/UserContent/UserScripts/{AllFrames,MainFrame}/{AtDocumentStart,AtDocumentEnd}`; webpack bundles it into checked-in files in `Client/Assets/`, so rebuild with `npm run build` and commit the output.
- **Logging** (ADR 0001): inject `logger: Logger = DefaultLogger.shared` and call `logger.log(_:level:category:)`; never log private user data.
- **Theming**: `ThemeManager` in `BrowserKit/Sources/Common/Theming/`, per-window themes; views adopt `ThemeApplicable` / `Themeable` and implement `applyTheme()`.
- **Strings**: all user-facing strings go in `firefox-ios/Shared/Strings.swift` via `MZLocalizedString(key:tableName:value:comment:)`, key ending in the current Nightly version (see `version.txt`), with a non-nil `tableName`, `value` and translator `comment`. String changes need l10n review.

## Contributing conventions

From `CONTRIBUTING.md`: Ray Wenderlich Swift style + SwiftLint; one issue per PR, no drive-by refactors; each commit builds on its own (PRs are squashed). Commit/PR titles: `<Add|Bugfix|Refactor|Remove|Bump> FXIOS-<jira #> [Area] <description>` (or `NO_TICKET`) — see recent `git log`.

## Personal userscripts

See Client/Frontend/TabContentsScripts for the runtime and native handlers. **Full guide: [docs-ai/userscripts-guide.md](docs-ai/userscripts-guide.md)**.
