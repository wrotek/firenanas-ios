// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Network
import Security

enum PersonalScriptNetwork {
    struct Failure: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    static func endpoint(_ options: [String: Any], hosts: [String]) throws -> (URL, Data) {
        guard let raw = options["url"] as? String, let url = URL(string: raw),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, hosts.map({ $0.lowercased() }).contains(host),
              host.contains("."), host.range(of: #"^[a-z0-9.-]+$"#, options: .regularExpression) != nil else {
            throw Failure(reason: "Network access requires HTTPS and an exact @connect host.")
        }
        let method = (options["method"] as? String ?? "GET").uppercased()
        guard ["GET", "POST", "PUT", "PATCH", "DELETE"].contains(method) else { throw Failure(reason: "Invalid method.") }
        let path = (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath) +
            (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        var lines = ["\(method) \(path) HTTP/1.0", "Host: \(host)", "Connection: close", "Accept-Encoding: identity"]
        if let headers = options["headers"] {
            guard let map = headers as? [String: String] else { throw Failure(reason: "Invalid headers.") }
            for (name, value) in map {
                guard ["accept", "content-type", "accept-language"].contains(name.lowercased()),
                      value.utf8.allSatisfy({ (32...126).contains($0) }) else { throw Failure(reason: "Header denied.") }
                lines.append("\(name): \(value)")
            }
        }
        guard options["data"] == nil || options["data"] is String else {
            throw Failure(reason: "Expected text request body.")
        }
        let body = Data((options["data"] as? String ?? "").utf8)
        if !body.isEmpty { lines.append("Content-Length: \(body.count)") }
        let request = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
        guard request.count <= 1024 * 1024 else { throw Failure(reason: "Request exceeds 1 MiB.") }
        return (url, request)
    }

    static func publicAddress(host: String) throws -> String {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var addresses: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &addresses) == 0, let addresses else {
            throw Failure(reason: "DNS lookup failed.")
        }
        defer { freeaddrinfo(addresses) }
        var current: UnsafeMutablePointer<addrinfo>? = addresses
        var selected: String?
        while let result = current {
            let ip = UnsafeRawPointer(result.pointee.ai_addr).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
            let number = UInt32(bigEndian: ip.s_addr)
            let a = number >> 24
            let b = (number >> 16) & 255
            guard !(a == 0 || a == 10 || a == 127 || a >= 224 || (a == 100 && (64...127).contains(b)) ||
                (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) ||
                (a == 192 && [0, 2, 88, 168].contains(b)) || (a == 198 && [18, 19, 51].contains(b)) ||
                (a == 203 && b == 0)) else { throw Failure(reason: "Private or reserved address denied.") }
            selected = selected ?? "\(a).\(b).\((number >> 8) & 255).\(number & 255)"
            current = result.pointee.ai_next
        }
        guard let selected else { throw Failure(reason: "No public IPv4 address.") }
        return selected
    }

    static func response(_ bytes: Data, url: URL, binary: Bool = false) throws -> [String: Any] {
        guard let separator = bytes.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: bytes[..<separator.lowerBound], encoding: .isoLatin1) else {
            throw Failure(reason: "Invalid HTTP response.")
        }
        let lines = head.components(separatedBy: "\r\n")
        let statusLine = lines[0].split(separator: " ", maxSplits: 2)
        guard statusLine.count >= 2, let status = Int(statusLine[1]), (200...599).contains(status),
              !(300...399).contains(status) else { throw Failure(reason: "Redirect or unsupported response.") }
        let body = bytes[separator.upperBound...]
        var headers = [String]()
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            guard pair.count == 2 else { throw Failure(reason: "Invalid response header.") }
            let name = pair[0].lowercased()
            let value = pair[1].trimmingCharacters(in: .whitespaces)
            if name == "transfer-encoding" || (name == "content-encoding" && value != "identity") {
                throw Failure(reason: "Unsupported response encoding.")
            }
            if name == "content-length", Int(value) != body.count { throw Failure(reason: "Incomplete response.") }
            if !["set-cookie", "set-cookie2"].contains(name) { headers.append(line) }
        }
        var result: [String: Any] = [
            "status": status, "statusText": statusLine.count > 2 ? String(statusLine[2]) : "",
            "finalUrl": url.absoluteString, "responseHeaders": headers.joined(separator: "\r\n"),
            "responseText": binary ? "" : String(decoding: body, as: UTF8.self)
        ]
        if binary { result["encoded"] = body.base64EncodedString() }
        return result
    }
}

private final class ScriptConnection: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.mozilla.userscripts.request")
    private let connection: NWConnection
    private var completed = false
    private var received = Data()

    init(host: String, address: String) {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, host)
        sec_protocol_options_set_verify_block(
            tls.securityProtocolOptions,
            { _, trust, complete in
            let reference = sec_trust_copy_ref(trust).takeRetainedValue()
            let policy = SecPolicyCreateSSL(true, host as CFString)
            complete(SecTrustSetPolicies(reference, policy) == errSecSuccess && SecTrustEvaluateWithError(reference, nil))
            }, queue)
        connection = NWConnection(host: NWEndpoint.Host(address), port: 443, using: NWParameters(tls: tls))
    }

    func cancel() { connection.cancel() }

    func exchange(_ request: Data, timeout: Double) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let finish: @Sendable (Result<Data, Error>) -> Void = { result in
                guard !self.completed else { return }
                self.completed = true
                self.connection.stateUpdateHandler = nil
                self.connection.cancel()
                continuation.resume(with: result)
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(.failure(PersonalScriptNetwork.Failure(reason: "Timed out.")))
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    self.connection.send(content: request, completion: .contentProcessed { error in
                        if let error { finish(.failure(error)) } else { self.read(finish) }
                    })
                case .cancelled: finish(.failure(CancellationError()))
                case .failed(let error): finish(.failure(error))
                default: break
                }
            }
            connection.start(queue: queue)
        }
    }

    private func read(_ finish: @escaping @Sendable (Result<Data, Error>) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32768) { data, _, done, error in
            if let data { self.received.append(data) }
            if self.received.count > 2 * 1024 * 1024 {
                finish(.failure(PersonalScriptNetwork.Failure(reason: "Response exceeds 2 MiB.")))
            } else if let error {
                finish(.failure(error))
            } else if done {
                finish(.success(self.received))
            } else { self.read(finish) }
        }
    }
}

extension PersonalScriptNetwork {
    static func fetch(url: URL, request: Data, timeout: Double) async throws -> Data {
        guard let host = url.host else { throw Failure(reason: "Missing hostname.") }
        let address = try await Task.detached { try publicAddress(host: host) }.value
        try Task.checkCancellation()
        let connection = ScriptConnection(host: host, address: address)
        return try await withTaskCancellationHandler {
            try await connection.exchange(request, timeout: timeout)
        } onCancel: { connection.cancel() }
    }
}
