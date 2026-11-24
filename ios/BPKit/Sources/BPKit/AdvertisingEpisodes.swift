// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Decides when a monitor "wakes up": it advertises after being silent for `quietGap` seconds.
/// A monitor advertises for a while after a measurement or a button press; one episode = one automatic read.
public struct AdvertisingEpisodes: Sendable {
    public let quietGap: TimeInterval
    private var lastSeen: [String: Date] = [:]

    public init(quietGap: TimeInterval) { self.quietGap = quietGap }

    /// Record a sighting. True if it starts a new episode.
    public mutating func seen(_ id: String, at date: Date) -> Bool {
        defer { lastSeen[id] = date }
        guard let last = lastSeen[id] else { return true }
        return date.timeIntervalSince(last) > quietGap
    }

    /// The app already talked to the device (pairing, manual read): the current advertising is not new.
    public mutating func handled(_ id: String, at date: Date) {
        lastSeen[id] = date
    }
}
