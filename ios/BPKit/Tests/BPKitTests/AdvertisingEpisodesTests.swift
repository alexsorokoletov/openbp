// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import BPKit

@Suite struct AdvertisingEpisodesTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func firstSightingStartsAnEpisode() {
        var e = AdvertisingEpisodes(quietGap: 60)
        let started = e.seen("A", at: t0)
        #expect(started)
    }

    @Test func continuousAdvertisingIsOneEpisode() {
        var e = AdvertisingEpisodes(quietGap: 60)
        _ = e.seen("A", at: t0)
        // Advertising every 2 s for 3 minutes: never a new episode.
        var newEpisodes = 0
        for s in stride(from: 2.0, through: 180, by: 2) where e.seen("A", at: t0 + s) { newEpisodes += 1 }
        #expect(newEpisodes == 0)
    }

    @Test func silenceThenAdvertisingIsANewEpisode() {
        var e = AdvertisingEpisodes(quietGap: 60)
        _ = e.seen("A", at: t0)
        let soon = e.seen("A", at: t0 + 30)
        let afterSilence = e.seen("A", at: t0 + 30 + 61)
        #expect(!soon)
        #expect(afterSilence)
    }

    @Test func devicesAreIndependent() {
        var e = AdvertisingEpisodes(quietGap: 60)
        _ = e.seen("A", at: t0)
        let other = e.seen("B", at: t0 + 1)
        #expect(other)
    }

    // After pairing or a manual read the device keeps advertising: that must not start an automatic read.
    @Test func handledDeviceDoesNotStartAnEpisode() {
        var e = AdvertisingEpisodes(quietGap: 60)
        e.handled("A", at: t0)
        let still = e.seen("A", at: t0 + 5)
        let later = e.seen("A", at: t0 + 5 + 61)
        #expect(!still)
        #expect(later)
    }
}
