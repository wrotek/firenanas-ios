// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import WebKit
import UniformTypeIdentifiers
import UserNotifications

final class PersonalScriptSetting: Setting {
    override func onClick(_ navigationController: UINavigationController?) {
        navigationController?.pushViewController(PersonalScriptList(style: .insetGrouped), animated: true)
    }
}

@MainActor
final class PersonalScriptList: UITableViewController, UIDocumentPickerDelegate {
    private var isSiteList = false
    weak var siteView: WKWebView? {
        didSet { if siteView != nil { isSiteList = true } }
    }
    var openTab: ((URL) -> Void)?
    private var visibleScripts: [PersonalScript] {
        guard isSiteList else { return library.scripts }
        guard let view = siteView else { return [] }
        guard let url = view.url?.absoluteString.components(separatedBy: "#").first else { return [] }
        return library.scripts.filter { item in
            guard view.configuration.websiteDataStore.isPersistent || item.allowInPrivateTabs == true,
                  let m = library.metadata(for: item) else { return false }
            return m.inclusions.contains { url.range(of: $0, options: .regularExpression) != nil }
                && !m.exclusions.contains { url.range(of: $0, options: .regularExpression) != nil }
        }
    }
    private let library = PersonalScriptLibrary.shared

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Userscripts"
        if let view = siteView {
            title = view.url?.host ?? "Userscripts"
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            })
            let actions = [true, false].map { enabled in
                UIAction(title: enabled ? "Reload with scripts" : "Reload without scripts") { [weak self, weak view] _ in
                    if let view { UserScriptManager.shared.reload(view, withScripts: enabled) }
                    self?.dismiss(animated: true)
                }
            }
            navigationItem.rightBarButtonItem = UIBarButtonItem(
                image: UIImage(systemName: "arrow.clockwise"),
                menu: UIMenu(children: actions)
            )
            return
        }
        let create = UIAction(title: "New script") { [weak self] _ in
            let template = """
            // ==UserScript==
            // @name My script
            // @match https://example.com/*
            // @grant none
            // ==/UserScript==

            """
            self?.edit(
                PersonalScript(
                    id: UUID(),
                    source: template,
                    enabled: true,
                    pageWorld: false,
                    installed: Date(),
                    modified: Date()
                )
            )
        }
        let local = UIAction(title: "Import file") { [weak self] _ in
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.javaScript, .plainText], asCopy: true)
            picker.delegate = self
            self?.present(picker, animated: true)
        }
        let remote = UIAction(title: "Import HTTPS URL") { [weak self] _ in
            let alert = UIAlertController(title: "Import userscript", message: nil, preferredStyle: .alert)
            alert.addTextField { $0.keyboardType = .URL; $0.autocapitalizationType = .none }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Review", style: .default) { _ in
                guard let url = URL(string: alert.textFields?.first?.text ?? "") else { return }
                self?.download(url)
            })
            self?.present(alert, animated: true)
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "plus"),
            menu: UIMenu(children: [create, local, remote])
        )
        navigationItem.rightBarButtonItem?.accessibilityLabel = "Add userscript"
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size <= 1024 * 1024 else {
                throw PersonalScriptMetadata.Invalid(reason: "Import limit is 1 MiB.")
            }
            try review(String(contentsOf: url, encoding: .utf8))
        } catch { show(error) }
    }

    func download(_ url: URL, replacing item: PersonalScript? = nil) {
        Task {
            do {
                guard url.scheme?.lowercased() == "https", url.host != nil, url.user == nil, url.password == nil else {
                    throw PersonalScriptMetadata.Invalid(reason: "Enter an HTTPS URL without credentials.")
                }
                let data = try await ScriptDownloadPolicy.data(url)
                guard let source = String(data: data, encoding: .utf8) else {
                    throw PersonalScriptMetadata.Invalid(reason: "Expected UTF-8 JavaScript.")
                }
                if let item {
                    let status = source == item.source ? "Up to date" : "Update available"
                    let checked = try library.recordCheck(for: item, status: status)
                    tableView.reloadData()
                    if source == item.source {
                        let alert = UIAlertController(title: "Already up to date", message: nil, preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: "OK", style: .default))
                        present(alert, animated: true)
                        return
                    }
                    try review(source, replacing: checked)
                } else { try review(source) }
            } catch {
                if let item {
                    _ = try? library.recordCheck(for: item, status: "Check failed")
                    tableView.reloadData()
                }
                show(error)
            }
        }
    }

    private func review(_ source: String, replacing item: PersonalScript? = nil) throws {
        let meta = try PersonalScriptMetadata(source: source)
        let summary = meta.fields.keys.sorted().map { key in
            "@" + key + " " + (meta.fields[key] ?? []).joined(separator: ", ")
        }.joined(separator: "\n")
        let alert = UIAlertController(title: meta.name, message: summary, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Review source", style: .default) { [weak self] _ in
                self?.edit(
                    PersonalScript(
                        id: item?.id ?? UUID(),
                        source: source,
                        enabled: false,
                        pageWorld: false,
                        lastUpdateCheck: item?.lastUpdateCheck,
                        updateStatus: item == nil ? nil : "Update installed",
                        previousSource: item?.source,
                        installed: item?.installed ?? Date(),
                        modified: Date()
                    )
                )
        })
        present(alert, animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let error = library.loadError { show(error) }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { visibleScripts.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = visibleScripts[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let meta = library.metadata(for: item)
        cell.textLabel?.text = meta?.name
        let scope = ((meta?.fields["match"] ?? []) + (meta?.fields["include"] ?? [])).joined(separator: ", ")
        let version = meta?.fields["version"]?.first
        let checked = item.lastUpdateCheck.map { "Checked " + $0.formatted(date: .abbreviated, time: .omitted) }
        cell.detailTextLabel?.numberOfLines = 2
        cell.detailTextLabel?.text = [version, scope, item.updateStatus, checked, library.lastError(item.id)]
            .compactMap { $0 }
            .joined(separator: " · ")
        if siteView?.configuration.websiteDataStore.isPersistent == false {
            cell.accessoryType = .disclosureIndicator
            return cell
        }
        let toggle = UISwitch()
        let site = siteView?.url?.host
        toggle.isOn = site.map(item.isEnabled(on:)) ?? item.enabled
        toggle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            do {
                var updated = self.library.scripts
                guard let idx = updated.firstIndex(where: { $0.id == item.id }) else { return }
                if let site {
                    var overrides = updated[idx].siteOverrides ?? [:]
                    overrides[site.lowercased()] = !updated[idx].isEnabled(on: site)
                    updated[idx].siteOverrides = overrides
                } else {
                    updated[idx].enabled.toggle()
                    updated[idx].siteOverrides = nil
                }
                try self.library.replace(updated)
            } catch {
                self.tableView.reloadData()
                self.show(error)
            }
        }, for: .valueChanged)
        cell.accessoryView = toggle
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        edit(visibleScripts[indexPath.row])
    }

    override func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard editingStyle == .delete else { return }
        do {
            var updated = library.scripts
            let id = visibleScripts[indexPath.row].id
            updated.removeAll { $0.id == id }
            try library.replace(updated)
            tableView.reloadData()
        } catch { show(error) }
    }

    private func duplicate(_ item: PersonalScript) {
        edit(
            PersonalScript(
                id: UUID(),
                source: item.source,
                enabled: false,
                pageWorld: item.pageWorld,
                watchURL: item.watchURL,
                dependencies: item.dependencies,
                installed: Date(),
                modified: Date()
            )
        )
    }

    override func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let item = visibleScripts[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let duplicate = UIAction(title: "Duplicate") { _ in
                self?.duplicate(item)
            }
            let export = UIAction(title: "Export .user.js") { _ in
                self?.export(item)
            }
            var actions = [duplicate, export]
            if let previous = item.previousSource {
                actions.append(UIAction(title: "Review previous version") { _ in
                    var restored = item
                    restored.source = previous
                    restored.enabled = false
                    restored.previousSource = item.source
                    self?.edit(restored)
                })
            }
            if let view = self?.siteView, let host = view.url?.host, item.isEnabled(on: host) {
                actions.append(UIAction(title: "Commands and errors") { [weak self, weak view] _ in
                    guard let self, let view else { return }
                    self.showCommands(item, in: view)
                })
                actions.append(UIAction(title: "Run in this page") { [weak self, weak view] _ in
                    guard let view else { return }
                    self?.run(item, in: view)
                })
            }
            if let meta = try? PersonalScriptMetadata(source: item.source),
               let urlString = (meta.fields["downloadURL"] ?? meta.fields["updateURL"])?.first,
               let url = URL(string: urlString) {
                actions.append(UIAction(title: "Review update") { _ in self?.download(url, replacing: item) })
            }
            return UIMenu(children: actions)
        }
    }

    private func run(_ item: PersonalScript, in view: WKWebView) {
        Task {
            do { try await library.run(item, in: view) } catch { show(error) }
        }
    }

    private func export(_ item: PersonalScript) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".user.js")
        do {
            try item.source.write(to: file, atomically: true, encoding: .utf8)
            let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: false)
            present(picker, animated: true)
        } catch { show(error) }
    }

    private func authorizeCommand(item: PersonalScript, in view: WKWebView) {
        guard !item.pageWorld else { return }
        library.interaction = .init(
            view: view,
            script: item.id,
            copyText: { UIPasteboard.general.string = $0 },
            openTab: { [weak self] url in self?.openTab?(url) },
            notify: { title, text in
                let center = UNUserNotificationCenter.current()
                guard try await center.requestAuthorization(options: [.alert]) else {
                    throw PersonalScriptMetadata.Invalid(reason: "Notifications are disabled.")
                }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = text
                let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                try await center.add(request)
            }
        )
    }

    private func showCommands(_ item: PersonalScript, in view: WKWebView) {
        guard library.scripts.contains(item),
            view.configuration.websiteDataStore.isPersistent || item.allowInPrivateTabs == true
        else { return }
        let world: WKContentWorld = item.pageWorld ? .page : .world(name: item.worldName)
        let script = """
            const state = globalThis[key];
            const commands = Array.from(state?.commands ?? [], ([id, command]) => [id, command.label]);
            return { error: state?.error ?? '', commands };
            """
        view.callAsyncJavaScript(
            script,
            arguments: ["key": item.worldName],
            in: nil,
            in: world
        ) { [weak self, weak view] result in
            guard let self, let view else { return }
            do {
                let info = try result.get() as? [String: Any]
                let commands = info?["commands"] as? [[String]] ?? []
                let error = info?["error"] as? String ?? ""
                let alert = UIAlertController(
                    title: "Userscript commands",
                    message: error.isEmpty ? "No execution error reported." : error,
                    preferredStyle: .alert
                )
                for entry in commands.prefix(32) where entry.count == 2 {
                    alert.addAction(UIAlertAction(title: entry[1], style: .default) { _ in
                        guard self.library.scripts.contains(item) else { return }
                        self.authorizeCommand(item: item, in: view)
                            view.callAsyncJavaScript(
                                "await globalThis[key]?.commands.get(id)?.callback()",
                                arguments: ["key": item.worldName, "id": entry[0]],
                                in: nil,
                                in: world
                            ) { result in
                            if case .failure(let error) = result { self.show(error) }
                            }
                    })
                }
                alert.addAction(UIAlertAction(title: "Close", style: .cancel))
                self.present(alert, animated: true)
            } catch { self.show(error) }
        }
    }

    private func edit(_ item: PersonalScript) {
        navigationController?.pushViewController(PersonalScriptEditor(item: item), animated: true)
    }
}

private extension UIViewController {
    func show(_ error: Error) {
        let alert = UIAlertController(title: "Userscripts", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

private final class PersonalScriptEditor: UIViewController {
    private let originalRevision: Date?
    private var item: PersonalScript
    private let editor = ScriptSourceView()
    private let mode = UISegmentedControl(items: ["Isolated world", "Page world"])
    private let navigation = UISegmentedControl(items: ["Once per document", "On URL change"])
    private let privateSwitch = UISwitch()
    init(item: PersonalScript) {
        originalRevision = PersonalScriptLibrary.shared.scripts.first(where: { $0.id == item.id })?.modified
        self.item = item
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Edit userscript"
        view.backgroundColor = .systemBackground
        editor.accessibilityIdentifier = "Userscripts.Source"
        editor.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        editor.textContainerInset.left = 52
        editor.autocapitalizationType = .none
        editor.autocorrectionType = .no
        editor.smartQuotesType = .no
        editor.smartDashesType = .no
        editor.text = item.source
        mode.selectedSegmentIndex = item.pageWorld ? 1 : 0
        navigation.selectedSegmentIndex = item.watchURL == true ? 1 : 0
        let privateLabel = UILabel()
        privateLabel.text = "Allow in Private Tabs"
        privateSwitch.isOn = item.allowInPrivateTabs == true
        privateSwitch.accessibilityLabel = privateLabel.text
        privateSwitch.accessibilityIdentifier = "Userscripts.AllowInPrivateTabs"
        let privateRow = UIStackView(arrangedSubviews: [privateLabel, privateSwitch])
        privateRow.alignment = .center
        privateRow.isLayoutMarginsRelativeArrangement = true
        privateRow.directionalLayoutMargins = .init(top: 4, leading: 16, bottom: 4, trailing: 16)
        let stack = UIStackView(arrangedSubviews: [mode, navigation, privateRow, editor])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .save, target: self, action: #selector(saveEdits)
        )
    }

    override var keyCommands: [UIKeyCommand]? {
        let save = UIKeyCommand(input: "s", modifierFlags: .command, action: #selector(saveEdits))
        save.discoverabilityTitle = "Save userscript"
        save.wantsPriorityOverSystemBehavior = true
        return [save]
    }

    @objc private func saveEdits() {
        guard presentedViewController == nil else { return }
        self.item.allowInPrivateTabs = privateSwitch.isOn
        self.item.source = self.editor.text
        self.item.modified = Date()
        self.item.watchURL = navigation.selectedSegmentIndex == 1
        self.item.pageWorld = mode.selectedSegmentIndex == 1
        do {
            let dependencies = try PersonalScriptMetadata(source: self.item.source).dependencies()
            let uncached = dependencies.map(\.url).filter { self.item.dependencies?[$0.absoluteString] == nil }
            if uncached.isEmpty { try self.save(); return }
            let alert = UIAlertController(
                title: "Download dependencies?",
                message: uncached.map(\.absoluteString).joined(separator: "\n"),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Download and save", style: .default) { _ in
                Task {
                    do {
                        var cached = self.item.dependencies ?? [:]
                        for url in uncached where cached[url.absoluteString] == nil {
                            cached[url.absoluteString] = try await ScriptDownloadPolicy.data(url)
                        }
                        guard self.navigationController?.topViewController === self else { return }
                        self.item.dependencies = cached
                        try self.save()
                    } catch { self.show(error) }
                }
            })
            self.present(alert, animated: true)
        } catch { self.show(error) }
    }
    private func save() throws {
        let library = PersonalScriptLibrary.shared
        var updated = library.scripts
        let index = updated.firstIndex(where: { $0.id == item.id })
        guard index.map({ updated[$0].modified }) == originalRevision else {
            throw PersonalScriptMetadata.Invalid(
                reason: "The script changed in another editor. Reopen it to edit the latest version."
            )
        }
        if let idx = index {
            updated[idx] = item
        } else { updated.append(item) }
        try library.replace(updated)
        navigationController?.popViewController(animated: true)
    }
}

private final class ScriptDownloadPolicy: NSObject, URLSessionTaskDelegate {
    static func data(_ url: URL) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: ScriptDownloadPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PersonalScriptMetadata.Invalid(reason: "Download failed. Use the direct HTTPS URL.")
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1024 * 1024 else {
                throw PersonalScriptMetadata.Invalid(reason: "Import limit is 1 MiB.")
            }
            data.append(byte)
        }
        return data
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private final class ScriptSourceView: UITextView {
    override func draw(_ rect: CGRect) {
        super.draw(rect)
        guard let font else { return }
        let content = textStorage.string as NSString
        let visible = rect.offsetBy(dx: -textContainerInset.left, dy: -textContainerInset.top)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: textContainer)
        guard glyphs.length > 0 else { return }
        let first = layoutManager.characterIndexForGlyph(at: glyphs.location)
        var number = 1 + content.substring(to: first).reduce(0) { $0 + ($1 == "\n" ? 1 : 0) }
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.secondaryLabel]
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, range, _ in
            let index = self.layoutManager.characterIndexForGlyph(at: range.location)
            guard index == 0 || content.character(at: index - 1) == 10 else { return }
            let label = String(number) as NSString
            label.draw(
                at: CGPoint(
                    x: self.textContainerInset.left - 8 - label.size(withAttributes: attributes).width,
                    y: used.minY + self.textContainerInset.top
                ),
                withAttributes: attributes
            )
            number += 1
        }
    }
}
