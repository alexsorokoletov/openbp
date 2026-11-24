// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

public enum BLEError: Error, CustomStringConvertible {
    case notPoweredOn(String)
    case timeout(String)
    case characteristicNotFound(String)
    case disconnected(String?)
    case coreBluetooth(String)

    public var description: String {
        switch self {
        case .notPoweredOn(let s): "Bluetooth is not on (\(s))"
        case .timeout(let s): "Timeout: \(s)"
        case .characteristicNotFound(let s): "Characteristic not found: \(s)"
        case .disconnected(let s): "Disconnected" + (s.map { ": \($0)" } ?? "")
        case .coreBluetooth(let s): "CoreBluetooth: \(s)"
        }
    }
}

/// A one-shot result that can arrive before or after someone waits for it.
/// All methods except `value` must run on `queue`.
final class Pending<T>: @unchecked Sendable {
    private let queue: DispatchQueue
    private var result: Result<T, Error>?
    private var continuation: CheckedContinuation<T, Error>?
    private var finished = false

    init(queue: DispatchQueue) { self.queue = queue }

    /// Call on `queue`. Only the first call has an effect.
    func resolve(_ r: Result<T, Error>) {
        guard !finished, result == nil else { return }
        if let continuation {
            finished = true
            self.continuation = nil
            continuation.resume(with: r)
        } else {
            result = r
        }
    }

    /// Waits for the result. Fails with `BLEError.timeout` after `timeout`, or `CancellationError` when the task is cancelled.
    func value(timeout: TimeInterval, label: String) async throws -> T {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                queue.async {
                    if let r = self.result {
                        self.finished = true
                        c.resume(with: r)
                        return
                    }
                    self.continuation = c
                    self.queue.asyncAfter(deadline: .now() + timeout) {
                        self.resolve(.failure(BLEError.timeout(label)))
                    }
                }
            }
        } onCancel: {
            queue.async { self.resolve(.failure(CancellationError())) }
        }
    }
}
