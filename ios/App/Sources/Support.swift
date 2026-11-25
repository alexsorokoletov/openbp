// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import Foundation
import Security

/// The 16-byte pairing key, one per app install, in the Keychain.
enum PairingKey {
    private static let account = "omron-pairing-key"

    static func load() -> [UInt8] {
        if let existing = read() { return existing }
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        save(bytes)
        return bytes
    }

    private static func read() -> [UInt8]? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account,
                                    kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              data.count == 16 else { return nil }
        return [UInt8](data)
    }

    private static func save(_ bytes: [UInt8]) {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account,
                                   kSecValueData as String: Data(bytes),
                                   kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// One serial log: every line gets a timestamp, goes to a file and to the in-app viewer, in real order.
final class LogSink: @unchecked Sendable {
    private let queue = DispatchQueue(label: "obp.log")
    let file: URL
    var onLine: (@MainActor (String) -> Void)?

    init(file: URL) { self.file = file }

    /// Application Support (not Documents), excluded from backup, encrypted while the phone is locked.
    static func defaultFile() -> URL {
        let dir = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var file = dir.appending(path: "obloodpressure.log")
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil,
                                           attributes: [.protectionKey: FileProtectionType.complete])
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
        return file
    }

    func write(_ line: String) {
        let text = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)) + " " + line
        queue.async {
            let data = Data((text + "\n").utf8)
            if let handle = try? FileHandle(forWritingTo: self.file) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: self.file, options: .completeFileProtection)
            }
            let onLine = self.onLine
            DispatchQueue.main.async { MainActor.assumeIsolated { onLine?(text) } }
        }
    }

    /// The last `maxLines` lines, for a support report. Without `includeReadings`, readings, raw memory and the
    /// pairing key are removed.
    func report(maxLines: Int = 1000, includeReadings: Bool) -> String {
        let all = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let lines = all.split(separator: "\n").suffix(maxLines).map(String.init)
        guard !includeReadings else { return lines.joined(separator: "\n") }
        return lines.compactMap(LogRedaction.redact).joined(separator: "\n")
    }

}

extension LocalDateTime {
    /// The phone's current wall time, Gregorian, in the current zone.
    static func now(zone: TimeZone = .current) -> LocalDateTime {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: .now)
        return LocalDateTime(year: c.year!, month: c.month!, day: c.day!, hour: c.hour!, minute: c.minute!, second: c.second!)
    }

    init(_ date: Date, zone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!, hour: c.hour!, minute: c.minute!, second: c.second!)
    }
}

extension FormatStyle where Self == Date.FormatStyle {
    /// "Mon, Nov 23, 8:14 PM": when a measurement was taken, in lists and details.
    static var measurementTime: Date.FormatStyle { .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute() }
}
