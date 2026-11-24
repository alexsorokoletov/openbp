// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Removes private data from log lines before a support report leaves the phone.
public enum LogRedaction {
    /// The pairing key travels in sent unlock frames right after the 1-byte command: keep only that byte
    /// (`> unlock 01…`). Replies carry no key: keep their 2-byte status (`< unlock 8100…`).
    public static func redactKey(_ line: String) -> String {
        let sent = line.range(of: #"> unlock "#, options: .regularExpression) != nil
        let pattern = sent ? #"(unlock [0-9a-f]{2})[0-9a-f]+"# : #"(unlock [0-9a-f]{4})[0-9a-f]+"#
        return line.replacingOccurrences(of: pattern, with: "$1…", options: .regularExpression)
    }

    /// Nil drops the line.
    public static func redact(_ line: String) -> String? {
        if line.range(of: #"[<>] unlock "#, options: .regularExpression) != nil { return redactKey(line) }
        // Memory frames, standard BLS indications, raw memory dumps and reading lines carry blood pressure values.
        let readingPatterns = [#"[<>] (rx|tx)[0-3] "#, #" 2A35 "#, #"^\S+\s+raw "#, #" reading "#]
        for pattern in readingPatterns where line.range(of: pattern, options: .regularExpression) != nil {
            return nil
        }
        return line
    }
}
