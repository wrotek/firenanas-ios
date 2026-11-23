// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit
import JavaScriptCore

struct PersonalScript: Codable, Identifiable, Equatable {
    let id: UUID
    var source: String
    var enabled: Bool
    var pageWorld: Bool
    var allowInPrivateTabs: Bool?
    var siteOverrides: [String: Bool]?
    var canRun: Bool { enabled || siteOverrides?.values.contains(true) == true }
    func isEnabled(on host: String) -> Bool { siteOverrides?[host.lowercased()] ?? enabled }

    var lastUpdateCheck: Date?
    var updateStatus: String?
    var previousSource: String?
    var watchURL: Bool?
    var dependencies: [String: Data]?
    var worldName: String {
        "personal-script-" + id.uuidString + "-" + String(modified.timeIntervalSinceReferenceDate.bitPattern)
    }
    let installed: Date
    var modified: Date
}

@MainActor
final class PersonalScriptLibrary {
    private static let syntaxContext = JSContext()
    private static let syntaxConstructor = syntaxContext?.evaluateScript("(async function(){}).constructor")
    private static let runtimeSource = Bundle.main.url(forResource: "PersonalScriptRuntime", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    static let actionAliases = [
        "setClipboard": "GM_setClipboard", "openInTab": "GM_openInTab", "notification": "GM_notification",
    ]
    @MainActor
    final class Interaction {
        weak var view: WKWebView?
        let script: UUID
        let expires = ProcessInfo.processInfo.systemUptime + 5
        let copyText: (String) -> Void
        let openTab: (URL) -> Void
        let notify: (String, String) async throws -> Void

        init(
            view: WKWebView,
            script: UUID,
            copyText: @escaping (String) -> Void,
            openTab: @escaping (URL) -> Void,
            notify: @escaping (String, String) async throws -> Void
        ) {
            self.view = view
            self.script = script
            self.copyText = copyText
            self.openTab = openTab
            self.notify = notify
        }
    }
    var interaction: Interaction?
    private static let operations = [
        "getValue", "setValue", "deleteValue", "listValues", "xmlHttpRequest", "setClipboard", "openInTab",
        "notification",
    ]
    private var installed = NSMapTable<WKUserContentController, NSArray>.weakToStrongObjects()
    static let shared = PersonalScriptLibrary()
    private struct Archive: Codable {
        var version = 2
        var scripts: [PersonalScript]
    }
    typealias Fetch = @Sendable (URL, Data, Double) async throws -> Data
    private let privateValues = NSMapTable<WKWebView, NSMutableDictionary>.weakToStrongObjects()

    fileprivate func privateStore(for view: WKWebView) -> NSMutableDictionary {
        if let store = privateValues.object(forKey: view) { return store }
        let store = NSMutableDictionary()
        privateValues.setObject(store, forKey: view)
        return store
    }

    fileprivate let fetch: Fetch
    fileprivate let file: URL
    private(set) var scripts = [PersonalScript]()
    private(set) var loadError: Error?
    private var compiled = [UUID: WKUserScript]()
    private var parsed = [UUID: PersonalScriptMetadata]()
    func metadata(for item: PersonalScript) -> PersonalScriptMetadata? { parsed[item.id] }

    var didChange: (() -> Void)?

    init(file: URL? = nil, fetch: @escaping Fetch = PersonalScriptNetwork.fetch) {
        self.fetch = fetch
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Userscripts/library.json")
        do {
            let data = try Data(contentsOf: self.file)
            let archive = try JSONDecoder().decode(Archive.self, from: data)
            guard (1...2).contains(archive.version) else {
                throw PersonalScriptMetadata.Invalid(reason: "Unknown userscript library version.")
            }
            (parsed, compiled) = try prepare(archive.scripts)
            scripts = archive.scripts
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
        } catch {
            loadError = error
        }
    }

    private func prepare(_ updated: [PersonalScript]) throws -> ([UUID: PersonalScriptMetadata], [UUID: WKUserScript]) {
        let previous = Dictionary(uniqueKeysWithValues: scripts.map { ($0.id, $0) })
        var metadata = [UUID: PersonalScriptMetadata]()
        var registrations = [UUID: WKUserScript]()
        for item in updated {
            guard metadata[item.id] == nil else { throw PersonalScriptMetadata.Invalid(reason: "Duplicate script identifier.") }
            if previous[item.id] == item, let cached = parsed[item.id] {
                metadata[item.id] = cached
                registrations[item.id] = compiled[item.id]
            } else {
                let parsed = try PersonalScriptMetadata(source: item.source)
                metadata[item.id] = parsed
                registrations[item.id] = try Self.compile(item, metadata: parsed)
            }
        }
        return (metadata, registrations)
    }

    func replace(_ updated: [PersonalScript]) throws {
        if let loadError { throw loadError }
        let (metadata, registrations) = try prepare(updated)
        try persist(updated)
        let retained = Set(updated.map(\.id))
        for old in scripts where !retained.contains(old.id) {
            let values = file.deletingLastPathComponent().appendingPathComponent(old.id.uuidString + ".values.json")
            try? FileManager.default.removeItem(at: values)
            try? FileManager.default.removeItem(at: errorFile(old.id))
        }
        parsed = metadata
        scripts = updated
        compiled = registrations
        didChange?()
    }

    private func persist(_ updated: [PersonalScript]) throws {
        let data = try JSONEncoder().encode(Archive(scripts: updated))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }

    func recordCheck(for item: PersonalScript, status: String) throws -> PersonalScript {
        guard let index = scripts.firstIndex(where: { $0.id == item.id && $0.modified == item.modified }) else {
            throw PersonalScriptMetadata.Invalid(reason: "Script changed while checking for updates.")
        }
        var updated = scripts
        updated[index].lastUpdateCheck = Date()
        updated[index].updateStatus = status
        try persist(updated)
        scripts = updated
        return updated[index]
    }

    fileprivate func errorFile(_ id: UUID) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(id.uuidString + ".error.txt")
    }

    func lastError(_ id: UUID) -> String? {
        try? String(contentsOf: errorFile(id), encoding: .utf8)
    }

    fileprivate static func allows(_ operation: String, _ metadata: PersonalScriptMetadata) -> Bool {
        let grants = metadata.fields["grant"] ?? []
        let legacyAllowed = actionAliases[operation].map(grants.contains) ?? false
        return legacyAllowed || operation == "reportError" || grants.contains("GM." + operation)
            || (operation == "xmlHttpRequest" && grants.contains("GM_xmlhttpRequest"))
    }

    func install(on controller: WKUserContentController, enabled: Bool = true, isPrivate: Bool = false) {
        if let previous = installed.object(forKey: controller) as? [ScriptValueHandler] {
            for handler in previous {
                handler.invalidate()
                controller.removeScriptMessageHandler(
                    forName: handler.operation,
                    contentWorld: .world(name: handler.worldName)
                )
            }
        }
        installed.removeObject(forKey: controller)
        guard enabled else { return }
        var handlers = [ScriptValueHandler]()
        let allowed = scripts.filter { !isPrivate || $0.allowInPrivateTabs == true }
        for script in allowed where script.canRun && !script.pageWorld {
            guard let meta = parsed[script.id] else { continue }
            for op in Self.operations + ["reportError"] where Self.allows(op, meta) {
                let handler = ScriptValueHandler(script: script, operation: op, metadata: meta, library: self)
                controller.addScriptMessageHandler(handler, contentWorld: .world(name: script.worldName), name: op)
                handlers.append(handler)
            }
        }
        installed.setObject(handlers as NSArray, forKey: controller)
        for item in allowed {
            if let script = compiled[item.id] { controller.addUserScript(script) }
        }
    }

    func run(_ script: PersonalScript, in view: WKWebView) async throws {
        guard scripts.contains(script),
            view.configuration.websiteDataStore.isPersistent || script.allowInPrivateTabs == true,
              let registration = compiled[script.id] else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            view.evaluateJavaScript(
                registration.source,
                in: nil,
                in: script.pageWorld ? .page : .world(name: script.worldName)
            ) { result in
                continuation.resume(with: result.map { _ in () })
            }
        }
    }

    private static func compile(_ script: PersonalScript, metadata: PersonalScriptMetadata? = nil) throws -> WKUserScript? {
        guard script.source.utf8.count <= 1024 * 1024 else {
            throw PersonalScriptMetadata.Invalid(reason: "Script source exceeds 1 MiB.")
        }
        let meta = try metadata ?? PersonalScriptMetadata(source: script.source)
        var sources = [String]()
        var resources = [String: String]()
        for descriptor in try meta.dependencies() {
            guard let data = script.dependencies?[descriptor.url.absoluteString] else {
                throw PersonalScriptMetadata.Invalid(reason: "Missing dependency: " + descriptor.url.absoluteString)
            }
            if let name = descriptor.name {
                resources[name] = data.base64EncodedString()
            } else {
                guard let code = String(data: data, encoding: .utf8) else {
                    throw PersonalScriptMetadata.Invalid(reason: "@require must be UTF-8 JavaScript.")
                }
                sources.append(code)
            }
        }
        sources.append(script.source)
        let body = sources.joined(separator: "\n;\n")
        let grants = meta.fields["grant"] ?? []
        let storageGrants =
            script.pageWorld ? [] : operations.map { "GM." + $0 } + ["GM_xmlhttpRequest"] + Array(actionAliases.values)
        guard !grants.contains("none") || grants.count == 1,
            grants.allSatisfy({
                ([
                    "none", "GM_addStyle", "GM.addStyle", "GM_getResourceText", "GM_getResourceURL",
                    "GM.getResourceText", "GM.getResourceUrl", "GM.getResourceURL", "GM_registerMenuCommand",
                    "GM_unregisterMenuCommand", "GM.registerMenuCommand", "GM.unregisterMenuCommand",
                ] + storageGrants).contains($0)
            })
        else {
            throw PersonalScriptMetadata.Invalid(reason: "This script requests an unsupported GM API.")
        }
        guard let context = syntaxContext, let constructor = syntaxConstructor else {
            throw PersonalScriptMetadata.Invalid(reason: "JavaScript validation unavailable.")
        }
        let arguments = [
            "GM", "GM_addStyle", "GM_xmlhttpRequest", "GM_getResourceText", "GM_getResourceURL",
            "GM_registerMenuCommand", "GM_unregisterMenuCommand", "GM_setClipboard", "GM_openInTab", "GM_notification",
        ]
        context.exception = nil
        _ = constructor.construct(withArguments: arguments + [body])
        if let exception = context.exception { throw PersonalScriptMetadata.Invalid(reason: exception.toString()) }
        guard script.canRun else { return nil }
        let config: [String: Any] = [
            "inclusions": meta.inclusions, "exclusions": meta.exclusions,
            "name": meta.name, "resources": resources, "enabled": script.enabled,
            "siteOverrides": script.siteOverrides ?? [:],
            "operations": operations.filter { grants.contains("GM." + $0) },
            "grants": grants, "idle": meta.runAt == "document-idle",
            "isolated": !script.pageWorld, "watchURL": script.watchURL ?? false, "state": script.worldName
        ]
        let data = try JSONSerialization.data(withJSONObject: config)
        guard let runtime = runtimeSource else {
            throw PersonalScriptMetadata.Invalid(reason: "Missing userscript runtime.")
        }
        let function = "async function(" + arguments.joined(separator: ",") + ") {\n" + body + "\n}"
        let source = runtime + "(" + String(decoding: data, as: UTF8.self) + ", " + function + ")"
        return WKUserScript(
            source: source,
            injectionTime: meta.runAt == "document-start" ? .atDocumentStart : .atDocumentEnd,
            forMainFrameOnly: meta.fields["noframes"] != nil,
            in: script.pageWorld ? .page : .world(name: script.worldName)
        )
    }
}

@MainActor
private final class ScriptValueHandler: NSObject, WKScriptMessageHandlerWithReply {
    let id: UUID
    let operation: String
    let metadata: PersonalScriptMetadata
    let worldName: String
    let revision: Date
    private var requests = [String: Task<Void, Never>]()
    weak var library: PersonalScriptLibrary?

    init(script: PersonalScript, operation: String, metadata: PersonalScriptMetadata, library: PersonalScriptLibrary) {
        self.id = script.id
        self.revision = script.modified
        self.worldName = script.worldName
        self.operation = operation
        self.metadata = metadata
        self.library = library
    }

    func invalidate() {
        for request in requests.values { request.cancel() }
        library = nil
    }

    private func performInteraction(
        _ args: [Any],
        message: WKScriptMessage,
        library: PersonalScriptLibrary,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        guard message.frameInfo.isMainFrame, let gesture = library.interaction, gesture.script == id,
            gesture.view === message.webView, gesture.expires >= ProcessInfo.processInfo.systemUptime
        else {
            replyHandler(nil, "Use the script's command in the site menu to authorize an interaction.")
            return
        }
        library.interaction = nil
        switch operation {
        case "setClipboard":
            guard args.count == 1, let text = args[0] as? String, text.utf8.count <= 65536 else {
                replyHandler(nil, "Expected up to 64 KiB of text")
                return
            }
            gesture.copyText(text)
        case "openInTab":
            guard args.count == 1, let text = args[0] as? String, let url = URL(string: text),
                  ["http", "https"].contains(url.scheme), url.host != nil, url.user == nil, url.password == nil else {
                replyHandler(nil, "Expected an HTTP or HTTPS URL")
                return
            }
            gesture.openTab(url)
        default:
            guard args.count == 2, let title = args[0] as? String, let body = args[1] as? String,
                title.count <= 128, body.count <= 2048
            else { replyHandler(nil, "Invalid notification"); return }
            Task {
                do { try await gesture.notify(title, body); replyHandler(true, nil) } catch {
                    replyHandler(nil, error.localizedDescription)
                }
            }
            return
        }
        replyHandler(true, nil)
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        let frame = message.frameInfo
        let origin = frame.securityOrigin
        guard let library, let entry = library.scripts.first(where: { $0.id == id }), !entry.pageWorld,
            entry.modified == revision, PersonalScriptLibrary.allows(operation, metadata),
            let view = message.webView,
            view.configuration.websiteDataStore.isPersistent || entry.allowInPrivateTabs == true,
              frame.isMainFrame || metadata.fields["noframes"] == nil,
              let url = frame.request.url, let host = url.host?.lowercased(), entry.isEnabled(on: host),
              ["https", "http"].contains(url.scheme), origin.protocol == url.scheme,
              origin.host.lowercased() == host, !host.hasSuffix(".localhost"), host != "localhost",
              host != "::1", host != "[::1]", !host.hasPrefix("127."),
              (url.port ?? (url.scheme == "https" ? 443 : 80)) ==
              (origin.port == 0 ? (url.scheme == "https" ? 443 : 80) : origin.port),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let args = message.body as? [Any] else { replyHandler(nil, "Access denied"); return }
        components.fragment = nil
        components.user = nil
        components.password = nil
        guard let address = components.string,
              metadata.inclusions.contains(where: { address.range(of: $0, options: .regularExpression) != nil }),
              !metadata.exclusions.contains(where: { address.range(of: $0, options: .regularExpression) != nil })
        else { replyHandler(nil, "URL outside script scope"); return }
        do {
            if PersonalScriptLibrary.actionAliases[operation] != nil {
                performInteraction(args, message: message, library: library, replyHandler: replyHandler)
                return
            }
            if operation == "reportError" {
                guard args.count == 1, let error = args[0] as? String, error.utf8.count <= 8192 else {
                    replyHandler(nil, "Invalid diagnostic")
                    return
                }
                let file = library.errorFile(id)
                if view.configuration.websiteDataStore.isPersistent, library.lastError(id) != error {
                    try Data(error.utf8).write(to: file, options: [.atomic, .completeFileProtection])
                }
                replyHandler(true, nil)
                return
            }
            if operation == "xmlHttpRequest" {
                guard let id = args.first as? String, UUID(uuidString: id) != nil else {
                    replyHandler(nil, "Invalid request identifier")
                    return
                }
                if args.count == 1 {
                    requests[id]?.cancel()
                    replyHandler(true, nil)
                    return
                }
                guard requests.count < 4, requests[id] == nil, args.count == 2, let options = args[1] as? [String: Any]
                else {
                    replyHandler(nil, "Expected request options")
                    return
                }
                let (target, request) = try PersonalScriptNetwork.endpoint(options, hosts: metadata.fields["connect"] ?? [])
                let timeout = min(30, max(1, (options["timeout"] as? Double ?? 30000) / 1000))
                let binary = options["responseType"] as? String == "arraybuffer"
                requests[id] = Task {
                    defer { requests.removeValue(forKey: id) }
                    do {
                        let data = try await library.fetch(target, request, timeout)
                        try Task.checkCancellation()
                        replyHandler(try PersonalScriptNetwork.response(data, url: target, binary: binary), nil)
                    } catch { replyHandler(nil, error.localizedDescription) }
                }
                return
            }
            let directory = library.file.deletingLastPathComponent()
            let store = directory.appendingPathComponent(id.uuidString + ".values.json")
            var values: [String: Any] = [:]
            let privateStore = view.configuration.websiteDataStore.isPersistent ? nil : library.privateStore(for: view)
            if let privateStore {
                values = privateStore[id] as? [String: Any] ?? [:]
            } else if FileManager.default.fileExists(atPath: store.path) {
                guard let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: store)) as? [String: Any]
                else { throw PersonalScriptMetadata.Invalid(reason: "Invalid stored values.") }
                values = saved
            }
            if operation == "listValues", args.isEmpty { replyHandler(Array(values.keys).sorted(), nil); return }
            guard let key = args.first as? String else { replyHandler(nil, "Expected string key"); return }
            switch (operation, args.count) {
            case ("getValue", 1):
                replyHandler(values[key].map { [$0] } ?? [], nil)
                return
            case ("setValue", 2): values[key] = args[1]
            case ("deleteValue", 1): values.removeValue(forKey: key)
            default: replyHandler(nil, "Invalid storage operation"); return
            }
            let data = try JSONSerialization.data(withJSONObject: values)
            guard data.count <= 1024 * 1024 else { replyHandler(nil, "Storage limit exceeded"); return }
            if let privateStore {
                privateStore[id] = values
            } else {
                try data.write(to: store, options: [.atomic, .completeFileProtection])
            }
            replyHandler(true, nil)
        } catch { replyHandler(nil, error.localizedDescription) }
    }
}
