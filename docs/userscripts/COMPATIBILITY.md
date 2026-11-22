# Userscript compatibility

**Fully supported within the tested scope.** The asynchronous storage APIs accept JSON-compatible values under string keys. GM.addStyle and GM_addStyle return a removable style element on documents that allow the style.

**Partial compatibility.** The table describes matching, networking, execution timing, resource handling, updates, and native interactions. GM.openInTab returns an acknowledgement. The caller does not receive a desktop tab object. The clipboard permission check and one-shot dispatch have an automated test with a substitute clipboard. OS notification delivery, actual pasteboard contents and opening the destination tab still require end-to-end verification.

**Unsupported.** Legacy synchronous storage, metadata-only updates and wildcard @connect are unavailable. Unknown metadata directives or GM grants cause a validation error.

| Feature | Status and behavior |
| --- | --- |
| Metadata | Reads name, namespace, description, version, author, repeated match/include/exclusion directives, timing, grants, frame policy, dependencies, network permissions and update URLs. Names and inclusion scope are required. Tested matching includes wildcard subdomains, ports and multiple patterns. Regex-literal includes are rejected. |
| Execution | Start and end map to WebKit document events. Idle uses a zero-delay timer from document-end. The editor allows explicit page-world and URL-change execution. A script runs in matching frames unless it declares @noframes. |
| GM.addStyle, GM_addStyle | Returns the inserted style element. A WebKit test verifies computed CSS. |
| GM.getValue, GM.setValue | Asynchronous JSON storage, isolated per UUID. Real WebKit tests cover missing-key fallback, writing, reading after recreation and denial of page-world access. |
| GM.listValues, GM.deleteValue | The same native store implements listing and deletion. The storage tests exercise both alongside a second script with an independent value namespace. |
| Legacy synchronous storage | Unsupported. Use the Promise APIs. |
| GM.xmlHttpRequest, GM_xmlhttpRequest | Partial. Exact @connect host, HTTPS on 443, IPv4, GET/POST/PUT/PATCH/DELETE, text bodies, bounded text/JSON/arraybuffer responses, callbacks and an abortable Promise. Tests exercise permission enforcement, JSON response parsing, cancellation and the abort callback. HTTP status, text and domain rejection were also checked against a live endpoint. Binary decoding is implemented and still needs end-to-end coverage. A live request through the GM API in WKWebView returned HTTP 200 from example.com and rejected a second, undeclared host. |
| GM.getResourceText, GM.getResourceURL, GM.getResourceUrl and legacy equivalents | A WebKit test exercises cached UTF-8 text via the legacy API. The other wrappers and base64 data URLs are implemented and awaiting end-to-end verification. Data URLs use application/octet-stream. |
| @require and @resource | Up to 16 direct HTTPS dependencies per script, 1 MiB each. Confirm downloads in the editor. Libraries execute in declared order in the same function body as the script. URL fragments, including integrity-fragment syntax, are rejected. |
| Menu commands | Register/unregister functions exist in legacy and GM forms. A WebKit test exercises legacy registration. Use the matching script's context menu under Userscripts for this site to invoke main-frame commands. |
| Clipboard, notification and open-in-tab | Partial. Legacy and GM names require an isolated-world grant and a main-frame command chosen by the user in the site menu. One privileged interaction is available per selection for five seconds. Clipboard accepts text, open-in-tab accepts HTTP(S), notifications require system authorization. These APIs return Promises. |
| Updates | Long-press a row to review a full replacement script from its downloadURL or updateURL. Saving a remote replacement disables it. The previous source is available for review. Updates are manual. Metadata-only update feeds are unsupported. |
