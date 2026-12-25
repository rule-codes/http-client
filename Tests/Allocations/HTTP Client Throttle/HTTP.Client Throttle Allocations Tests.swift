#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import Cardinal
    import Clock_Concurrency
    import Clock_Throttle
    import HTTP
    import HTTP_Client
    import HTTP_Client_Throttle
    import IETF_RFC_9110
    import Throttle
    import Testing

    extension Allocations {
        static let client = HTTP.Client.answered { _ in IETF.RFC.`9110`.Message.Response<[Byte]>(status: .ok) }

        // CEILING: A paced client holds the closures it sends over, one of them for uploading a body.
        @Test
        func `paced clients`() throws {
            let limits = [try Throttle(2, per: .seconds(1))]
            let limiter = Clock.Limiter<Int, ContinuousClock>(limits, clock: ContinuousClock())
            let backoff = try Throttle.Backoff(first: .seconds(1), ceiling: .seconds(8))
            Self.record("HTTP.Client.Whole.init()", expected: 0) {
                Benchmark.consume(HTTP.Client.Whole())
            }
            Self.record("HTTP.Client.limited(by:for:)", expected: 4) {
                Benchmark.consume(Self.client.limited(by: limiter, for: 1))
            }
            Self.record("HTTP.Client.limited(to:clock:)", expected: 5) {
                Benchmark.consume(Self.client.limited(to: limits, clock: ContinuousClock()))
            }
            Self.record("HTTP.Client.retrying(limit:backoff:clock:)", expected: 2) {
                Benchmark.consume(Self.client.retrying(limit: Cardinal(2), backoff: backoff, clock: ContinuousClock()))
            }
        }
    }
#endif
