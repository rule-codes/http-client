#if !hasFeature(Embedded)
    import HTTP

    extension HTTP.Client {
        package static func within<Value: Sendable, Failure: Swift.Error>(
            _ limit: Duration,
            clock: some Clock<Duration>,
            after sent: AsyncStream<Bool>? = nil,
            _ operation: @escaping @Sendable () async throws(Failure) -> Value
        ) async throws(Failure) -> Value? {
            let outcome = await withTaskGroup(of: Result<Value, Failure>?.self) { group in
                group.addTask {
                    do throws(Failure) {
                        return .success(try await operation())
                    } catch {
                        return .failure(error)
                    }
                }
                group.addTask {
                    if let sent {
                        for await abandoned in sent where abandoned { return nil }
                    }
                    do {
                        try await clock.sleep(for: limit)
                    } catch {
                        return nil
                    }
                    return nil
                }
                defer { group.cancelAll() }
                guard let first = await group.next() else { return Result<Value, Failure>?.none }
                return first
            }
            return try outcome?.get()
        }
    }
#endif
