// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import Foundation

/// Runs at most `limit` operations at a time; the others wait their turn, first come first served.
/// Spares the portal, which runs short of database connections under load.
public actor ConcurrencyLimiter {
    private let limit: Int
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(limit: Int) {
        precondition(limit > 0)
        self.limit = limit
    }

    public func run<Value: Sendable>(_ operation: @Sendable () async throws -> Value) async throws -> Value {
        await acquire()
        defer { release() }
        return try await operation()
    }

    private func acquire() async {
        if running < limit {
            running += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            running -= 1
        } else {
            // The slot goes straight to the next in line: `running` doesn't change.
            waiters.removeFirst().resume()
        }
    }
}

/// Shares one in-flight request between the callers that ask for the same thing at the same time,
/// instead of sending it twice. Nothing is kept once it finishes: the next call fetches again.
public actor SharedRequest<Value: Sendable> {
    private var inFlight: Task<Value, Error>?

    public init() {}

    public func value(_ operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let inFlight { return try await inFlight.value }
        let task = Task { try await operation() }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }
}
