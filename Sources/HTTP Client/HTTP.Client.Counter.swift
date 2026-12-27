public import HTTP
import IETF_RFC_9110
import Synchronization

extension HTTP.Client {
    // UNFROZEN: a counter may count more kinds of answer
    public final class Counter: Swift.Sendable {
        // SAFETY: a lock, because the counts are read and reset from another task than the one that sends. Each access is one short increment or read.
        let counts: Mutex<(sent: Swift.Int, absent: Swift.Int, unchanged: Swift.Int)>

        public init() {
            counts = Mutex((0, 0, 0))
        }
    }
}

extension HTTP.Client.Counter {
    public func counting(_ client: HTTP.Client) -> HTTP.Client {
        client.wrapped { [self] client in
            HTTP.Client { [self] request throws(HTTP.Client.Error) in
                counts.withLock { $0.sent &+= 1 }
                let response = try await client.send(request)
                if response.status == .notFound { counts.withLock { $0.absent &+= 1 } }
                if response.status == .notModified { counts.withLock { $0.unchanged &+= 1 } }
                return response
            }
        }
    }

    public func tally() -> (sent: Swift.Int, absent: Swift.Int, unchanged: Swift.Int) {
        counts.withLock { counts in
            defer { counts = (0, 0, 0) }
            return counts
        }
    }
}
