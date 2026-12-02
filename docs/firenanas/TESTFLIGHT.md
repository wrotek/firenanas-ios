# TestFlight distribution

Firenanas is distributed through TestFlight. The TestFlight build is an archive of the personal **Fennec** scheme in its Debug configuration. That configuration reads the team, bundle identifier and display name from the gitignored `firefox-ios/Client/Configuration/Personal.local.xcconfig` described in [BUILD.md](../userscripts/BUILD.md), so the development build and the TestFlight build share one setup. The app and its six extensions use automatic signing, and exporting the archive re-signs them with an Apple Distribution certificate and App Store profiles.

Apple granted the Default Web Browser entitlement (`com.apple.developer.web-browser`) to `com.boothw.Fennec`, so the app requests it and Firenanas can be set as the default browser. The App ID must have the Default Web Browser capability enabled in Certificates, Identifiers & Profiles; `-allowProvisioningUpdates` then regenerates the profiles with it.

## One-time App Store Connect setup

1. In Certificates, Identifiers & Profiles, confirm that the identifiers `com.boothw.Fennec` and its `.ActionExtension`, `.CredentialProvider`, `.NotificationService`, `.ShareTo`, `.Sticker` and `.WidgetKit` suffixes exist and that the app group `group.com.boothw.Fennec` is assigned to them. Automatic signing creates them during the first device build.
2. In App Store Connect, open Business and accept any pending agreement. Uploads fail while the Apple Developer Program License Agreement is unaccepted.
3. In Apps, choose New App. Select iOS, enter the name Firenanas, choose a primary language, select the bundle ID `com.boothw.Fennec`, enter a SKU such as `firenanas-ios` and keep full access. Use a variant of the name if App Store Connect reports it taken. The on-device name comes from `MOZ_BUNDLE_DISPLAY_NAME`.
4. After the first upload, open TestFlight → Test Information and fill in the beta app description, feedback email, privacy policy URL and the Beta App Review contact. Use `https://github.com/wrotek/firenanas-ios/blob/boothw/dev/docs/firenanas/PRIVACY.md` as the privacy policy URL, which is also the Privacy Notice link on the welcome screen. Select that sign-in is not required. In the review notes, explain that Firenanas is a WKWebView browser based on Firefox for iOS and that it is set up to be the default browser.

The app's Info.plist sets `ITSAppUsesNonExemptEncryption` to false, so App Store Connect does not ask the export compliance question for each build.

## Archive and upload from the macOS host

Stop any build of this tree in the VM first, because the VM and the host share in-tree build state. Sign in to the developer account in Xcode Settings → Accounts with the Admin or Account Holder role, which is required to create the distribution certificate and profiles.

From the repository root on the host, archive the app.

```sh
xcodebuild archive -project firefox-ios/Client.xcodeproj -scheme Fennec -configuration Debug -destination 'generic/platform=iOS' -archivePath ~/Library/Developer/Xcode/Archives/Firenanas.xcarchive -allowProvisioningUpdates -skipMacroValidation -skipPackagePluginValidation
```

Confirm that the archive requests the default-browser entitlement. The following command must print the `com.apple.developer.web-browser` key.

```sh
codesign -d --entitlements - --xml ~/Library/Developer/Xcode/Archives/Firenanas.xcarchive/Products/Applications/Client.app | grep web-browser
```

Export a signed App Store Connect package to inspect it without uploading.

```sh
xcodebuild -exportArchive -archivePath ~/Library/Developer/Xcode/Archives/Firenanas.xcarchive -exportOptionsPlist docs/firenanas/ExportOptions-Export.plist -exportPath ~/Desktop/Firenanas-export -allowProvisioningUpdates
```

Upload with the same command and `docs/firenanas/ExportOptions-Upload.plist`, or open the archive in Xcode's Organizer and choose Distribute App → App Store Connect → Distribute. Both options let Xcode assign the next free build number, because every Info.plist in the project fixes `CFBundleVersion` at 1.

## Public link

App Store Connect processes the build in about 15 to 30 minutes. Add it to an internal group to check it on a device. Then create an external group, add the build and submit it for Beta App Review. After approval, enable the group's public link to share the build.
