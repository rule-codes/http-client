#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import Cardinal
    import Clock_Concurrency
    import Clock_Rate_Limiter
    import HTTP
    import HTTP_Client
    import HTTP_Client_Rate
    import IETF_RFC_9110
    import Rate
    import Testing

    extension Allocations {
        static let client = HTTP.Client.answered { _ in IETF.RFC.`9110`.Message.Response<[Byte]>(status: .ok) }
        static let limits = [try! Rate.Limit(2, per: .seconds(1))]
        static let limiter = Rate.Limiter<Int, ContinuousClock>(limits, clock: ContinuousClock())
        static let backoff = try! Rate.Limit.Backoff(first: .seconds(1), ceiling: .seconds(8))

        @Test
        func `paced clients`() {
            Self.record("HTTP.Client.Whole.init()", expected: 0) {
                Benchmark.consume(HTTP.Client.Whole())
            }
            Self.record("HTTP.Client.limited(by:for:)", expected: 3) {
                Benchmark.consume(Self.client.limited(by: Self.limiter, for: 1))
            }
            Self.record("HTTP.Client.limited(to:clock:)", expected: 5) {
                Benchmark.consume(Self.client.limited(to: Self.limits, clock: ContinuousClock()))
            }
            Self.record("HTTP.Client.retrying(limit:backoff:clock:)", expected: 2) {
                Benchmark.consume(Self.client.retrying(limit: Cardinal(2), backoff: Self.backoff, clock: ContinuousClock()))
            }
        }
    }
#endif
