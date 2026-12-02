# Building personal Fennec

Open the repository on a Mac with the project dependencies installed using the repository's bootstrap instructions. In Xcode, add the Apple Developer account that owns the development team. Create `firefox-ios/Client/Configuration/Personal.local.xcconfig` with the following settings, using the team ID from the developer account and a unique reverse-DNS app identifier.

```xcconfig
PERSONAL_TEAM = YOUR_TEAM_ID
MOZ_BUNDLE_ID = your.unique.Fennec
MOZ_BUNDLE_DISPLAY_NAME = Firenanas
```

The Debug project configuration imports this gitignored file. Keep the identifier stable across builds to retain access to the app container, shared group and keychain. The group name is `group.$(MOZ_BUNDLE_ID)`. The extensions use suffixes on the same bundle identifier.

Open `firefox-ios/Client.xcodeproj`, select **Fennec**, choose an iPad simulator and press Run. For a device build, connect and pair the unlocked iPad, enable Developer Mode on it, select it as the run destination and press Run. Allow Xcode automatic signing to provision the app and its embedded extensions. Check Signing & Capabilities on the failing target if Xcode reports a profile mismatch.

The main application requests default-browser registration (`com.apple.developer.web-browser`), push, multipath, AutoFill, its app group and keychain group. Apple granted the default-browser entitlement to `com.boothw.Fennec` only, so a build with another bundle identifier or team must remove that key from `FennecApplication.entitlements` or Xcode fails to provision it. The fork still omits browser app installation (`com.apple.developer.browser.app-installation`), which Apple has not granted. The credential provider also requests AutoFill. The original team's previous successful launch does not establish authorization for another team.

To distribute the app through TestFlight, follow [TESTFLIGHT.md](../firenanas/TESTFLIGHT.md).

To inspect what a device build actually received, run the following on macOS with APP set to the built Debug-iphoneos/Client.app directory.

```sh
for target in "$APP" "$APP"/PlugIns/*.appex; do
    echo "$target"
    codesign -d --entitlements :- "$target"
    security cms -D -i "$target/embedded.mobileprovision" | plutil -extract Entitlements xml1 -o - -
done
```

For a clean checkout on the build Mac, install the dependencies described in firefox-ios/README.md, run `sh ./bootstrap.sh` at the repository root and open the project. If Xcode asks to enable the pinned ModifiedCopy macro dependency, review and enable it. To exercise the userscript tests from Terminal, use a simulator name available in `xcrun simctl list devices available`.

```sh
xcodebuild -project firefox-ios/Client.xcodeproj -scheme Fennec -configuration Debug -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' -testPlan UnitTest -only-testing:ClientTests/PersonalScriptMetadataTests -only-testing:ClientTests/PersonalScriptWebKitTests -only-testing:ClientTests/PersonalScriptNetworkTests test
```

## First script on iPad

Open Settings → Userscripts → Add userscript → New script. Replace the template with the following source, save, and open https://example.com/ in a normal tab. The page heading should show an increasing count after each reload and after relaunching Fennec.

```javascript
// ==UserScript==
// @name         Example visit counter
// @version      1.0
// @match        https://example.com/*
// @run-at       document-end
// @grant        GM.getValue
// @grant        GM.setValue
// ==/UserScript==
const count = 1 + await GM.getValue('visits', 0);
await GM.setValue('visits', count);
document.querySelector('h1').textContent = 'Userscript visit ' + count;
```

Open the browser menu, expand the site tools and choose **Userscripts for this site**. Disable the script for the hostname and reload. The website's original heading should appear. Re-enable and reload to resume the counter.
