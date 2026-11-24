// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Testing
@testable import BPKit

// Lines are real formats from protocol/captures/raw (pairing key and readings must not leave the phone by default).
@Suite struct LogRedactionTests {
    @Test func pairingKeyIsCut() {
        let line = "21:49:20 > unlock 0000112233445566778899aabbccddeeff"
        let out = LogRedaction.redact(line)
        // Only the command byte: the key starts right after it.
        #expect(out == "21:49:20 > unlock 00…")
        #expect(!(out ?? "").contains("001122"))
    }

    @Test func replyKeepsItsStatus() {
        // Replies carry no key; the 2-byte status tells "unlocked" (8100) from "wrong key" (8101).
        #expect(LogRedaction.redact("21:50:36 < unlock 8101000000000000000000000000000000") == "21:50:36 < unlock 8101…")
    }

    @Test(arguments: [
        "21:50:36 > tx0 0801000f880a0084",
        "21:50:36 < rx1 0001ffff9c4200690000000000000000",
        "21:03:49 2A35 166e0046005300000000000000003c000000 → 110/70 pulse 60 at -",
        "20:50:45   raw 4655513c15aa17ff000300005aa5",
        "22:01:00 reading 120/80 pulse 70",
    ])
    func readingLinesAreDropped(line: String) {
        #expect(LogRedaction.redact(line) == nil)
    }

    @Test func otherLinesStay() {
        let line = "21:17:10 clock (Omron): was 2017-05-13T10:31:59 → set"
        #expect(LogRedaction.redact(line) == line)
    }
}
