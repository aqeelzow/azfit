import Foundation

/// Runs attempts side by side and keeps the first that succeeds.
enum Race {
    /// Returns the first success and cancels the rest (it waits for them to finish unwinding). Throws the last error
    /// when every attempt fails.
    static func firstSuccess<T: Sendable>(_ attempts: [@Sendable () async throws -> T]) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            for attempt in attempts { group.addTask { try await attempt() } }
            var lastError: any Error = CancellationError()
            while true {
                let result: T?
                do {
                    result = try await group.next()
                } catch {
                    lastError = error
                    continue
                }
                guard let value = result else { throw lastError }
                group.cancelAll()
                return value
            }
        }
    }

    /// Runs `work`, throwing `error` if it hasn't finished after `limit`, so a lookup or handshake that never answers
    /// can't leave a connection stuck connecting.
    static func within<T: Sendable>(
        _ limit: Duration, orThrow error: any Error, _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw error
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() else { throw error }
            return value
        }
    }
}
