# Firenanas privacy policy

Effective 30 November 2026.

Firenanas is an independent web browser for iPhone and iPad based on the open-source Firefox for iOS code published by Mozilla. It is developed by Michal Booth-Wrotkowski and is not affiliated with or endorsed by Mozilla. This policy describes what Firenanas sends over the network and what stays on your device.

## What the developer collects

The developer collects no data. Firenanas has no developer-operated server, analytics, advertising or tracking. The developer receives only what Apple shares through TestFlight, which is crash reports and the feedback you choose to submit.

## Data stored on your device

Your browsing history, bookmarks, open tabs, saved passwords, addresses, payment cards, settings and userscripts are stored on your device. Passwords and payment cards are encrypted. Deleting the app removes this data, and Settings → Data Management clears browsing data.

## Services Firenanas contacts by default

Like any browser, Firenanas sends your IP address, device type and browser version to each server it contacts.

- **Websites.** Pages you open are loaded directly from the websites. Websites may set cookies and collect data under their own policies. Enhanced Tracking Protection blocks known trackers by default.
- **Search engine.** Text you type in the address bar is sent to your selected search engine (Google by default) to provide search suggestions. Searches are sent there when you submit them. You can change the engine or turn suggestions off in Settings → Search.
- **Mozilla Remote Settings.** Firenanas downloads browser configuration, such as the list of search engines and their icons, from Mozilla's Remote Settings service. These downloads contain no personal information.
- **Breach alerts.** Firenanas downloads Mozilla Monitor's public list of breached websites and compares it with your saved logins on your device. Your logins are not sent.
- **Website icons.** Icons for shortcuts, bookmarks and history are downloaded from the corresponding websites.

## Usage data and crash reports

Sending technical and interaction data, the daily usage ping and crash reports to Mozilla are off by default. If you turn on technical and interaction data in the Support section of Settings, Firenanas sends anonymous usage measurements to Mozilla under [Mozilla's privacy notice](https://www.mozilla.org/privacy/firefox/). This build includes no crash-reporting service and no experiments service, so the crash report and studies settings send nothing.

## Optional features

These features contact third parties only when you use them.

- **Mozilla account and Sync.** If you sign in, Firenanas uses Mozilla's servers to authenticate you and to synchronize bookmarks, history, passwords and tabs. Synced data is end-to-end encrypted. Mozilla's privacy notice applies.
- **Email masks.** If you use Firefox Relay email masks, Firenanas contacts Mozilla's Relay service with your Mozilla account.
- **Home page stories.** Stories are off by default. If you turn them on in Settings → Homepage, the home page shows a story list and loads its images from Mozilla's image service and from publishers. Turning stories off stops these downloads.
- **Sponsored shortcuts.** Sponsored shortcuts are off by default. If you turn them on in Settings → Homepage → Shortcuts, Firenanas requests them from Mozilla's advertising service with a random identifier that is not linked to your identity or your browsing.
- **Userscripts.** Scripts that you add run only on the websites they match. A script can make network requests to the hosts it declares, and a script installed from a web address downloads its source and updates from that address.
- **Location, camera and microphone.** Websites can request these only with your permission, which iOS asks for.

## VPN

Firefox for iOS includes a built-in VPN operated by Mozilla. Firenanas does not offer a VPN. The feature is removed from this build, so Firenanas never routes your browsing through a VPN or proxy and never contacts Mozilla's VPN service.

## Children

Firenanas is not directed at children and does not knowingly collect data from them.

## Changes and contact

Changes to this policy are published in this file, with a new effective date. The history of this file is public in the [Firenanas repository](https://github.com/wrotek/firenanas-ios). Contact the developer at michal@boothw.com.
