// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Matches typed text against suggestion candidates to produce an inline completion.
public enum InlineCompletion {
    /// Returns the part of the first candidate that extends `typed`, compared case-insensitively,
    /// or nil when no candidate is longer than `typed` and starts with it.
    public static func suffix(completing typed: String, from candidates: [String]) -> String? {
        let prefix = typed.lowercased()
        guard !prefix.isEmpty else { return nil }
        let match = candidates.first { $0.count > typed.count && $0.lowercased().hasPrefix(prefix) }
        return match.map { String($0.dropFirst(typed.count)) }
    }
}
