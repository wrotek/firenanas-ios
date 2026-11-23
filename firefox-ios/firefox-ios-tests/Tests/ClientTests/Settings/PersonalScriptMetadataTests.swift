// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest
import WebKit
import UIKit
import UniformTypeIdentifiers
@testable import Client

final class PersonalScriptMetadataTests: XCTestCase {
    func testScopeAndTiming() throws {
        let metadata = try PersonalScriptMetadata(source: """
        // ==UserScript==
        // @name Test
        // @match *://*.example.org/*
        // @match https://second.test/path*
        // @exclude-match https://*.example.org/private/*
        // @run-at document-start
        // @grant GM.getValue
        // @noframes
        // ==/UserScript==
        """)
        func matches(_ url: String) -> Bool {
            metadata.inclusions.contains { url.range(of: $0, options: .regularExpression) != nil } &&
            !metadata.exclusions.contains { url.range(of: $0, options: .regularExpression) != nil }
        }
        XCTAssertTrue(matches("https://example.org/"))
        XCTAssertTrue(matches("http://a.b.example.org:8080/a"))
        XCTAssertTrue(matches("https://second.test/path?q=1"))
        XCTAssertFalse(matches("https://example.org/private/1"))
        XCTAssertFalse(matches("https://example.org.evil.test/"))
        XCTAssertFalse(matches("file://example.org/a"))
        XCTAssertEqual(metadata.runAt, "document-start")
        XCTAssertEqual(metadata.fields["grant"], ["GM.getValue"])
        XCTAssertNotNil(metadata.fields["noframes"])
    }

    func testIncompleteAndInvalidMetadata() {
        for body in ["", "// @name NoScope", "// @match https://example.org/*",
                     "// @name Invalid\n// @match https://*example.org/*",
                     "// @name Invalid\n// @match https://example.org/*\n// @run-at someday"] {
            XCTAssertThrowsError(try PersonalScriptMetadata(source: "// ==UserScript==\n\(body)\n// ==/UserScript=="))
        }
    }
}

@MainActor
final class PersonalScriptWebKitTests: XCTestCase {
    func testPersistenceAndExecutionWorlds() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("library.json")
        let library = PersonalScriptLibrary(file: file)
        let item = PersonalScript(
            id: UUID(),
            source: """
                // ==UserScript==
                // @name Execution test
                // @match https://example.com/*
                // @run-at document-end
                // @grant GM_addStyle
                // @grant GM.addStyle
                // ==/UserScript==
                window.fixtureGlobal = true;
                document.body.dataset.count = String(Number(document.body.dataset.count || 0) + 1);
                const temporary = GM.addStyle('body { color: red !important; }');
                temporary.remove();
                GM_addStyle('body { color: rgb(1, 2, 3); }');
                """,
            enabled: true,
            pageWorld: false,
            installed: Date(),
            modified: Date()
        )
        try library.replace([item])
        let restored = PersonalScriptLibrary(file: file)
        XCTAssertEqual(restored.scripts.first?.id, item.id)
        let config = WKWebViewConfiguration()
        restored.install(on: config.userContentController)
        let web = WKWebView(frame: .zero, configuration: config)
        web.loadHTMLString("<body>Fixture</body>", baseURL: URL(string: "https://example.com/test"))
        for _ in 0..<100 {
            if try await web.evaluateJavaScript("document.body?.dataset.count ?? ''") as? String == "1" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let state = try await web.evaluateJavaScript("""
            [document.body.dataset.count, typeof fixtureGlobal, getComputedStyle(document.body).color]
            """)
        XCTAssertEqual(state as? [String], ["1", "undefined", "rgb(1, 2, 3)"])
    }
    func testPageWorldTimingSPAAndDependencies() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = PersonalScriptLibrary(file: root.appendingPathComponent("library.json"))
        let source = """
        // ==UserScript==
        // @name Page test
        // @match https://example.com/*
        // @exclude https://example.com/private*
        // @require https://cdn.example/test.js
        // @resource label https://cdn.example/label
        // @grant GM_getResourceText
        // @grant GM_registerMenuCommand
        // @run-at document-start
        // ==/UserScript==
        window.fixture = () => prefix + GM_getResourceText("label");
        window.runs = (window.runs || 0) + 1;
        GM_registerMenuCommand("Change title", () => { document.title = "changed"; });
        """
        var item = PersonalScript(
            id: UUID(),
            source: source,
            enabled: true,
            pageWorld: true,
            installed: Date(),
            modified: Date()
        )
        item.watchURL = true
        item.dependencies = ["https://cdn.example/test.js": Data("const prefix = 'hello ';".utf8),
                             "https://cdn.example/label": Data("fixture".utf8)]
        try library.replace([item])
        let config = WKWebViewConfiguration()
        library.install(on: config.userContentController)
        let web = WKWebView(frame: .zero, configuration: config)
        let url = try XCTUnwrap(URL(string: "https://example.com/test"))
        let page = try XCTUnwrap(
            Bundle.main.url(forResource: "userscripts-lifecycle", withExtension: "html", subdirectory: "test-fixtures")
        )
        web.loadSimulatedRequest(URLRequest(url: url), responseHTML: try String(contentsOf: page, encoding: .utf8))
        for _ in 0..<100 {
            if try await web.evaluateJavaScript("window.seen || ''") as? String == "hello fixture" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let seen = try await web.evaluateJavaScript("window.seen || ''")
        XCTAssertEqual(seen as? String, "hello fixture")
        _ = try await web.evaluateJavaScript("history.pushState({}, '', '/next')")
        for _ in 0..<100 {
            if try await web.evaluateJavaScript("window.runs") as? Int == 2 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let runs = try await web.evaluateJavaScript("window.runs")
        XCTAssertEqual(runs as? Int, 2)
        let label = try await web.evaluateJavaScript(
            "globalThis['" + item.worldName + "'].commands.values().next().value.label"
        )
        XCTAssertEqual(label as? String, "Change title")
    }

    func testCrossOriginDenialAndFrameImpersonation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = PersonalScriptLibrary(file: root.appendingPathComponent("library.json"))
        let source = """
        // ==UserScript==
        // @name Permission checks
        // @match https://example.com/*
        // @grant GM.xmlHttpRequest
        // @grant GM.setValue
        // @connect api.example.org
        // @noframes
        // @run-at document-end
        // ==/UserScript==
        try {
          await GM.xmlHttpRequest({url: 'https://unauthorized.example/'});
          document.body.dataset.request = 'allowed';
        } catch { document.body.dataset.request = 'denied'; }
        """
        let item = PersonalScript(
            id: UUID(),
            source: source,
            enabled: true,
            pageWorld: false,
            installed: Date(),
            modified: Date()
        )
        try library.replace([item])
        let config = WKWebViewConfiguration()
        library.install(on: config.userContentController)
        let probe = """
        if (window !== top) {
          window.webkit.messageHandlers.setValue.postMessage(['spoofed', true])
            .then(() => parent.postMessage('spoofed', '*'), () => parent.postMessage('blocked', '*'));
        }
        """
        config.userContentController.addUserScript(
            WKUserScript(
                source: probe,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: false,
                in: .world(name: item.worldName)
            )
        )
        let web = WKWebView(frame: .zero, configuration: config)
        let url = try XCTUnwrap(URL(string: "https://example.com/test"))
        web.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <body><script>addEventListener('message', e => document.body.dataset.frame = e.data)</script>
            <iframe sandbox="allow-scripts" srcdoc="<p>Frame</p>"></iframe></body>
            """)
        var result = ""
        for _ in 0..<100 {
            result =
                try await web.evaluateJavaScript(
                    "[document.body?.dataset.request, document.body?.dataset.frame].join('/')"
                ) as? String ?? ""
            if result == "denied/blocked" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(result, "denied/blocked")
    }

    func testFirefoxRegistrationRefreshAndPrivateTabs() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = PersonalScriptLibrary(file: directory.appendingPathComponent("library.json"))
        let registrar = UserScriptManager(personalScripts: library)
        let normal = WKWebView()
        let privateConfig = WKWebViewConfiguration()
        privateConfig.websiteDataStore = .nonPersistent()
        let privateTab = WKWebView(frame: .zero, configuration: privateConfig)
        for view in [normal, privateTab] {
            registrar.injectUserScriptsIntoWebView(
                view,
                isPrivateTab: view === privateTab,
                nightMode: false,
                noImageMode: false,
                backgroundAudio: false
            )
        }
        let source = """
        // ==UserScript==
        // @name Refresh
        // @match https://example.com/*
        // ==/UserScript==
        document.body.dataset.marker = 'local-registration-test';
        """
        var script = PersonalScript(
            id: UUID(),
            source: source,
            enabled: true,
            pageWorld: false,
            installed: Date(),
            modified: Date()
        )
        func registrations(_ view: WKWebView) -> Int {
            view.configuration.userContentController.userScripts.filter {
                $0.source.contains("local-registration-test")
            }.count
        }
        try library.replace([script])
        XCTAssertEqual(registrations(normal), 1)
        try library.replace([script])
        XCTAssertEqual(registrations(normal), 1)
        XCTAssertEqual(registrations(privateTab), 0)
        script.allowInPrivateTabs = true
        try library.replace([script])
        XCTAssertEqual(registrations(privateTab), 1)
        XCTAssertEqual(
            PersonalScriptLibrary(file: directory.appendingPathComponent("library.json")).scripts.first?
                .allowInPrivateTabs,
            true
        )
        script.allowInPrivateTabs = false
        try library.replace([script])
        XCTAssertEqual(registrations(privateTab), 0)
        script.enabled = false
        try library.replace([script])
        XCTAssertEqual(registrations(normal), 0)
        script.enabled = true
        try library.replace([script])
        XCTAssertEqual(registrations(normal), 1)
        XCTAssertEqual(registrations(privateTab), 0)
    }

    func testClipboardRequiresOneAuthorizedCommand() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = PersonalScriptLibrary(file: directory.appendingPathComponent("library.json"))
        let source = """
        // ==UserScript==
        // @name Clipboard
        // @match https://example.com/*
        // @grant GM.setClipboard
        // @grant GM_registerMenuCommand
        // @run-at document-end
        // ==/UserScript==
        GM_registerMenuCommand("Copy", async () => {
          try { await GM.setClipboard("selected text"); return "copied"; }
          catch { return "denied"; }
        });
        document.body.dataset.ready = "yes";
        """
        let item = PersonalScript(
            id: UUID(),
            source: source,
            enabled: true,
            pageWorld: false,
            installed: Date(),
            modified: Date()
        )
        try library.replace([item])
        let config = WKWebViewConfiguration()
        library.install(on: config.userContentController)
        let web = WKWebView(frame: .zero, configuration: config)
        let url = try XCTUnwrap(URL(string: "https://example.com/"))
        web.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<body>Test</body>")
        for _ in 0..<100 {
            if try await web.evaluateJavaScript("document.body?.dataset.ready || ''") as? String == "yes" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        func invoke() async throws -> String? {
            try await withCheckedThrowingContinuation { continuation in
                web.callAsyncJavaScript(
                    "return await globalThis[key].commands.values().next().value.callback()",
                    arguments: ["key": item.worldName],
                    in: nil,
                    in: .world(name: item.worldName)
                ) { result in
                    continuation.resume(with: result.map { $0 as? String })
                }
            }
        }
        let initial = try await invoke()
        XCTAssertEqual(initial, "denied")
        var contents = ""
        library.interaction = .init(
            view: web,
            script: item.id,
            copyText: { contents = $0 },
            openTab: { _ in XCTFail() },
            notify: { _, _ in XCTFail() }
        )
        let permitted = try await invoke()
        XCTAssertEqual(permitted, "copied")
        XCTAssertEqual(contents, "selected text")
        let repeated = try await invoke()
        XCTAssertEqual(repeated, "denied")
    }

    func testBridgeNetworkingAndCancellation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = PersonalScriptLibrary(file: directory.appendingPathComponent("library.json")) { url, _, _ in
            XCTAssertEqual(url.host, "authorized.example")
            if url.path == "/slow" { try await Task.sleep(nanoseconds: 10_000_000_000) }
            return Data("HTTP/1.0 200 OK\r\nContent-Length: 2\r\n\r\n42".utf8)
        }
        let source = """
        // ==UserScript==
        // @name Network
        // @match https://example.com/*
        // @grant GM.xmlHttpRequest
        // @connect authorized.example
        // @run-at document-end
        // ==/UserScript==
        const result = await GM.xmlHttpRequest({url: 'https://authorized.example/', responseType: 'json'});
        const request = GM.xmlHttpRequest({url: 'https://authorized.example/slow',
          onabort: () => { document.body.dataset.aborted = 'yes'; }});
        request.abort();
        try { await request; } catch { document.body.dataset.answer = String(result.response); }
        """
        let item = PersonalScript(
            id: UUID(),
            source: source,
            enabled: true,
            pageWorld: false,
            installed: Date(),
            modified: Date()
        )
        try library.replace([item])
        let config = WKWebViewConfiguration()
        library.install(on: config.userContentController)
        let web = WKWebView(frame: .zero, configuration: config)
        let url = try XCTUnwrap(URL(string: "https://example.com/"))
        web.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<body>Test</body>")
        var result = ""
        for _ in 0..<100 {
            result =
                try await web.evaluateJavaScript(
                    "[document.body?.dataset.answer, document.body?.dataset.aborted].join('/')"
                ) as? String ?? ""
            if result == "42/yes" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(result, "42/yes")
    }

    func testArchiveMigrationAndUnknownVersionProtection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("library.json")
        try Data(#"{"version":1,"scripts":[]}"#.utf8).write(to: file)
        let library = PersonalScriptLibrary(file: file)
        XCTAssertNil(library.loadError)
        try library.replace([])
        let migrated = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        XCTAssertEqual(migrated?["version"] as? Int, 2)
        let future = Data(#"{"version":99,"scripts":[]}"#.utf8)
        try future.write(to: file)
        let unknown = PersonalScriptLibrary(file: file)
        XCTAssertThrowsError(try unknown.replace([]))
        XCTAssertEqual(try Data(contentsOf: file), future)
    }

    func testUntrustedFileOpensReviewBeforeInstallation() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".user.js")
        defer { try? FileManager.default.removeItem(at: file) }
        let name = "Untrusted-" + UUID().uuidString
        let source = "// ==UserScript==\n// @name " + name + "\n// @match https://example.com/*\n// @grant GM.setValue\n// ==/UserScript=="
        try source.write(to: file, atomically: true, encoding: .utf8)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let list = PersonalScriptList(style: .insetGrouped)
        let navigation = UINavigationController(rootViewController: list)
        window.rootViewController = navigation
        window.isHidden = false
        defer { window.isHidden = true }
        list.loadViewIfNeeded()
        list.documentPicker(UIDocumentPickerViewController(forOpeningContentTypes: [.data]), didPickDocumentsAt: [file])
        let alert = try XCTUnwrap(list.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.title, name)
        XCTAssertTrue(alert.message?.contains("GM.setValue") == true)
        XCTAssertEqual(alert.actions.map(\.title), ["Cancel", "Review source"])
        XCTAssertFalse(PersonalScriptLibrary.shared.scripts.contains { $0.source == source })
    }

    func testInvalidScriptCannotEscapeURLGuard() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = PersonalScriptLibrary(file: directory.appendingPathComponent("library.json"))
        let source = "// ==UserScript==\n// @name Invalid\n// @match https://example.com/*\n// ==/UserScript==\n}); alert(1); ({"
        let script = PersonalScript(
            id: UUID(),
            source: source,
            enabled: true,
            pageWorld: false,
            installed: Date(),
            modified: Date()
        )
        XCTAssertThrowsError(try library.replace([script]))
        XCTAssertTrue(library.scripts.isEmpty)
    }

    func testGrantScopedBridgeInRealWebKit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("library.json")
        let library = PersonalScriptLibrary(file: file)
        let source = """
        // ==UserScript==
        // @name Storage
        // @match https://example.com/*
        // @grant GM.setValue
        // @grant GM.getValue
        // @grant GM.listValues
        // @grant GM.deleteValue
        // @run-at document-end
        // ==/UserScript==
        const last = await GM.getValue("count", 0);
        await GM.setValue("count", last + 1);
        await GM.setValue("temporary", {example: true});
        await GM.deleteValue("temporary");
        document.body.dataset.keys = (await GM.listValues()).join(',');
        document.body.dataset.count = String(last + 1);
        """
        let other = """
        // ==UserScript==
        // @name Independent storage
        // @match https://example.com/*
        // @grant GM.getValue
        // @run-at document-end
        // ==/UserScript==
        document.body.dataset.other = String(await GM.getValue("count", "empty"));
        """
        try library.replace([source, other].map {
                PersonalScript(
                    id: UUID(),
                    source: $0,
                    enabled: true,
                    pageWorld: false,
                    allowInPrivateTabs: true,
                    installed: Date(),
                    modified: Date()
                )
        })
        for (isPrivate, expected) in [(false, "1"), (true, "1"), (true, "1"), (false, "2")] {
            let restored = PersonalScriptLibrary(file: file)
            let config = WKWebViewConfiguration()
            if isPrivate { config.websiteDataStore = .nonPersistent() }
            restored.install(on: config.userContentController, isPrivate: isPrivate)
            let web = WKWebView(frame: .zero, configuration: config)
            let url = try XCTUnwrap(URL(string: "https://example.com/test"))
            web.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<body>Test</body>")
            var count: String?
            for _ in 0..<100 {
                count = try await web.evaluateJavaScript("document.body?.dataset.count ?? ''") as? String
                if count == expected { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTAssertEqual(count, expected)
            let scope = try await web.evaluateJavaScript("[document.body.dataset.keys, document.body.dataset.other]")
            XCTAssertEqual(scope as? [String], ["count", "empty"])
            let visible = try await web.evaluateJavaScript("typeof window.webkit?.messageHandlers?.setValue")
            XCTAssertEqual(visible as? String, "undefined")
            withExtendedLifetime(restored) {}
        }
    }
}

final class PersonalScriptNetworkTests: XCTestCase {
    func testPermissionsAndDestinations() throws {
        let options = ["url": "https://example.org/data"]
        XCTAssertNoThrow(try PersonalScriptNetwork.endpoint(options, hosts: ["example.org"]))
        XCTAssertThrowsError(try PersonalScriptNetwork.endpoint(options, hosts: ["elsewhere.example"]))
        XCTAssertThrowsError(try PersonalScriptNetwork.endpoint(["url": "http://example.org"], hosts: ["example.org"]))
        XCTAssertThrowsError(try PersonalScriptNetwork.endpoint(["url": "https://example.org/", "headers": ["Cookie": "a=b"]], hosts: ["example.org"]))
        for address in ["127.0.0.1", "192.168.1.2", "10.0.0.1", "169.254.169.254", "100.64.0.1", "224.0.0.1"] {
            XCTAssertThrowsError(try PersonalScriptNetwork.publicAddress(host: address))
        }
        XCTAssertEqual(try PersonalScriptNetwork.publicAddress(host: "93.184.216.34"), "93.184.216.34")
    }

    func testResponseRules() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/"))
        let ok = Data("HTTP/1.0 200 OK\r\nContent-Length: 2\r\nSet-Cookie: secret\r\n\r\nok".utf8)
        let result = try PersonalScriptNetwork.response(ok, url: url)
        XCTAssertEqual(result["responseText"] as? String, "ok")
        XCTAssertEqual(result["responseHeaders"] as? String, "Content-Length: 2")
        let redirect = Data("HTTP/1.0 302 Redirect\r\nLocation: https://elsewhere.example\r\n\r\n".utf8)
        XCTAssertThrowsError(try PersonalScriptNetwork.response(redirect, url: url))
    }
}
