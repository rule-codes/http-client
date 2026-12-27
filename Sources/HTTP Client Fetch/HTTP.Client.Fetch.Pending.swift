#if arch(wasm32)
    import HTTP
    import HTTP_Client
    import Synchronization

    extension HTTP.Client.Fetch {
        enum Pending {}
    }

    extension HTTP.Client.Fetch.Pending {
        // SAFETY: a lock, because the host completes a request in a call that cannot await. Each access adds or removes one continuation.
        static let waiting = Mutex<(last: Int32, continuations: [Int32: CheckedContinuation<[UInt8]?, Never>])>((0, [:]))

        static func add(_ continuation: CheckedContinuation<[UInt8]?, Never>) -> Int32 {
            waiting.withLock { waiting in
                waiting.last &+= 1
                waiting.continuations[waiting.last] = continuation
                return waiting.last
            }
        }

        static func complete(_ id: Int32, _ count: Int32) {
            guard let continuation = waiting.withLock({ $0.continuations.removeValue(forKey: id) }) else { return }
            guard count >= 0 else {
                continuation.resume(returning: nil)
                return
            }
            var bytes = [UInt8](repeating: 0, count: Int(count))
            bytes.withUnsafeMutableBytes { buffer in
                _ = unsafe _take(id, buffer.baseAddress, count)
            }
            continuation.resume(returning: bytes)
        }
    }

    @_extern(wasm, module: "http_client_fetch", name: "take")
    private func _take(_ id: Int32, _ pointer: UnsafeMutableRawPointer?, _ capacity: Int32) -> Int32

    @_expose(wasm, "http_client_fetch_complete")
    public func _complete(_ id: Int32, _ count: Int32) {
        HTTP.Client.Fetch.Pending.complete(id, count)
    }
#endif
