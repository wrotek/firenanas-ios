# Repository instructions

The `docs-ai/` guides linked below are gitignored and exist only in the maintainer's checkout. Public build notes for this fork are in [docs/userscripts/BUILD.md](docs/userscripts/BUILD.md).

## Global instructions

- Commit the changes for each completed task before reporting it finished. Leave unrelated working-tree changes out of the commit.
- When refactoring existing code, check relevant files for existing tests and update them if necessary.
- When adding new code, prefer to write easily mockable and testable code, and include tests where applicable.
- Limit the amount of comments you put in the code to a strict minimum. You should almost never add comments, except sometimes on non-trivial code, function definitions if the arguments aren't self-explanatory, and class definitions and their members.
- Do not remove existing comments unless they are directly related to what you are changing.

## Projects and architecture

- Develop Firefox in `firefox-ios/Client.xcodeproj` with the `Fennec` scheme. Channel configuration lives in `firefox-ios/Client/Configuration/`. Focus uses the `Focus` scheme in `focus-ios/Blockzilla.xcodeproj`.
- Put reusable modules in `BrowserKit/`. Read the relevant decision in `adr/` before changing Redux, navigation, feature flags, or logging. Redux screens, tab managers, and themes are scoped by `WindowUUID`. Coordinators own navigation. **Full guide: [docs-ai/architecture-guide.md](docs-ai/architecture-guide.md)**.
- Built-in WebKit scripts live in `Client/Frontend/UserContent/UserScripts/`. After JavaScript changes and after merging upstream, run `npm run build`. The generated bundles in `Client/Assets/` are gitignored, and the Xcode build fails when one is missing. Use `npm run dev` for watch mode with source maps.
- Personal userscripts live in `Client/Frontend/TabContentsScripts/`. Settings and the expanded site menu expose the editor and per-tab controls. Registration changes affect future documents. **Full guide: [docs-ai/userscripts-guide.md](docs-ai/userscripts-guide.md)**. [Design rationale](docs-ai/plans/2026-11-21-userscripts.md).
- Desktop and Android Firefox are cloned read-only at `~/dev/firefox` as the reference implementation. To study how desktop does something before building or fixing it here, follow [.claude/skills/firefox-desktop-analysis/SKILL.md](.claude/skills/firefox-desktop-analysis/SKILL.md).

## Build and test

Run `./bootstrap.sh` for Firefox or `./bootstrap.sh focus` for Focus. Bootstrap installs the SwiftLint version pinned in `.swiftlint-version`. The Client build phase and pre-push hook run SwiftLint using `.swiftlint.yml`. Check the root README for the required Xcode version and follow [the Xcode upgrade runbook](docs/xcode-upgrade.md) when changing it.

Use `fxios test` to build Firefox for testing. Prefer the Xcode MCP build and test tools when connected. For CLI tests, use the Fennec scheme and select a plan from `firefox-ios/firefox-ios-tests/Tests/`. **Full guide: [docs-ai/build-guide.md](docs-ai/build-guide.md)**.

## Contributions

Follow [CONTRIBUTING.md](CONTRIBUTING.md) and the repository’s Swift style. Keep each PR scoped to one issue and each commit buildable. Use the provided PR template and update the relevant sections. Find the GitHub ticket number at the bottom of the Jira ticket. Use the commit and PR title format `<Add|Bugfix|Refactor|Remove|Bump> FXIOS-<jira #> [Area] <description>`, or `NO_TICKET` when applicable.

## Local checkout

Work on `boothw/dev` and push it to `origin`, the public fork. Never push to `upstream` (mozilla-mobile). The repository Git config sets the commit identity. The VM and host share one working tree. Run Git from one side and serialize builds across both machines because Nimbus and Glean write into the checkout. **Full guide: [docs-ai/local-checkout-guide.md](docs-ai/local-checkout-guide.md)**.

Build and test on the simulator in the VM. Deploy to the physical iPad with `build-ipad.fish` on the host and inspect `.host-logs/latest.log` for failures. Keep personal signing changes in their own commit. Archive TestFlight builds on the host with `archive-testflight.fish` or [docs/firenanas/TESTFLIGHT.md](docs/firenanas/TESTFLIGHT.md). Apple granted `com.apple.developer.web-browser` to `com.boothw.Fennec` only; `browser.app-installation` stays out. The Fennec configuration defines `FIRENANAS_NO_VPN`, which compiles out Mozilla's VPN feature flags and manager; other channels keep it. Usage data, the daily usage ping, crash reports, studies, sponsored shortcuts and homepage stories default to off through `AppConstants.default*`. Keep [docs/firenanas/PRIVACY.md](docs/firenanas/PRIVACY.md) accurate when changing network behaviour. **Full guide: [docs-ai/ipad-deploy-guide.md](docs-ai/ipad-deploy-guide.md)**.
