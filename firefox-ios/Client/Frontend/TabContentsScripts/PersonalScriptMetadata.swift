// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

struct PersonalScriptMetadata {
    struct Invalid: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    let fields: [String: [String]]
    let inclusions: [String]
    let exclusions: [String]
    var name: String { fields["name"]?.first ?? "" }
    var runAt: String { fields["run-at"]?.first ?? "document-idle" }

    init(source: String) throws {
        let lines = source.components(separatedBy: .newlines).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let start = lines.firstIndex(of: "// ==UserScript=="),
              let end = lines.firstIndex(of: "// ==/UserScript=="), start < end else {
            throw Invalid(reason: "Expected a complete userscript metadata block.")
        }
        let directives: Set<String> = [
            "name", "namespace", "description", "version", "author", "match", "include", "exclude", "exclude-match",
            "run-at", "grant", "noframes", "require", "resource", "connect", "updateURL", "downloadURL",
            "license", "homepage", "homepageURL", "supportURL", "icon", "icon64"
        ]
        var values = [String: [String]]()
        for line in lines[(start + 1)..<end] where line.hasPrefix("//") {
            let text = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("@") else { continue }
            let pair = text.dropFirst().split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard let key = pair.first else { throw Invalid(reason: "Empty metadata directive.") }
            guard directives.contains(String(key)) else { throw Invalid(reason: "Unsupported directive: @" + key) }
            let value = pair.dropFirst().first.map(String.init) ?? ""
            guard key == "noframes" || !value.isEmpty else { throw Invalid(reason: "Missing value for @\(key).") }
            values[String(key), default: []].append(value)
        }
        guard values["name"]?.count == 1 else { throw Invalid(reason: "Specify one @name.") }
        for key in ["updateURL", "downloadURL"] {
            if let urls = values[key] {
                guard urls.count == 1, let url = URL(string: urls[0]), url.scheme == "https",
                      url.host != nil, url.user == nil, url.password == nil else {
                    throw Invalid(reason: "@\(key) requires one HTTPS URL without credentials.")
                }
            }
        }
        fields = values
        inclusions = try (values["match"] ?? []).map(Self.matchPattern) + (values["include"] ?? []).map(Self.glob)
        exclusions = try (values["exclude-match"] ?? []).map(Self.matchPattern) + (values["exclude"] ?? []).map(Self.glob)
        guard !inclusions.isEmpty else { throw Invalid(reason: "Specify a @match or @include URL.") }
        guard ["document-idle", "document-start", "document-end"].contains(runAt) else {
            throw Invalid(reason: "Unsupported @run-at.")
        }
    }

    private static func escapedGlob(_ text: String) -> String {
        text.components(separatedBy: "*").map(NSRegularExpression.escapedPattern(for:)).joined(separator: ".*")
    }

    private static func glob(_ text: String) throws -> String {
        guard !text.hasPrefix("/") else { throw Invalid(reason: "Regular-expression includes are unsupported.") }
        return "^" + escapedGlob(text) + "$"
    }

    private static func matchPattern(_ text: String) throws -> String {
        if text == "<all_urls>" { return "^https?://" }
        let parts = text.components(separatedBy: "://")
        guard parts.count == 2, ["*", "http", "https"].contains(parts[0]),
              let slash = parts[1].firstIndex(of: "/") else { throw Invalid(reason: "Invalid match pattern: \(text)") }
        let host = String(parts[1][..<slash]).lowercased()
        let wildcard = host.hasPrefix("*.")
        let domain = wildcard ? String(host.dropFirst(2)) : host
        var hostPattern = "[^/:]+"
        if host != "*" {
            guard domain.range(of: #"^[a-z0-9-]+(?:\.[a-z0-9-]+)*$"#, options: .regularExpression) != nil else {
                throw Invalid(reason: "Invalid match host: \(host)")
            }
            hostPattern = (wildcard ? #"(?:[^./:]+\.)*"# : "") + NSRegularExpression.escapedPattern(for: domain)
        }
        let scheme = parts[0] == "*" ? "https?" : parts[0]
        return "^" + scheme + "://" + hostPattern + "(?::[0-9]+)?" + escapedGlob(String(parts[1][slash...])) + "$"
    }
}

extension PersonalScriptMetadata {
    struct Dependency {
        let name: String?
        let url: URL
    }

    func dependencies() throws -> [Dependency] {
        func parse(_ raw: String, name: String?) throws -> Dependency {
            guard let url = URL(string: raw), url.scheme == "https", url.host != nil,
                  url.user == nil, url.password == nil, url.fragment == nil else {
                throw Invalid(reason: "Dependency requires a direct HTTPS URL without credentials or fragment.")
            }
            return Dependency(name: name, url: url)
        }
        var result = try (fields["require"] ?? []).map { try parse($0, name: nil) }
        var names = Set<String>()
        for entry in fields["resource"] ?? [] {
            let pair = entry.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard pair.count == 2, names.insert(String(pair[0])).inserted else {
                throw Invalid(reason: "Each @resource needs a unique name and URL.")
            }
            result.append(try parse(String(pair[1]), name: String(pair[0])))
        }
        guard result.count <= 16 else { throw Invalid(reason: "Maximum of 16 dependencies per script.") }
        return result
    }
}
