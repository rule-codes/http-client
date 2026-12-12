#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Cardinal
    import HTTP
    import HTTP_Client
    import HTTP_Client_Network
    import Testing

    extension Allocations {
        @Test
        func `network clients`() {
            Self.record("HTTP.Client.network(limit:timeout:)", expected: 2) {
                Benchmark.consume(HTTP.Client.network(limit: Cardinal(1024), timeout: .seconds(5)))
            }
            Self.record("HTTP.Client.network(limit:timeout:clock:)", expected: 2) {
                Benchmark.consume(HTTP.Client.network(limit: Cardinal(1024), timeout: .seconds(5), clock: ContinuousClock()))
            }
            Self.record("HTTP.Client.Streaming.network(timeout:)", expected: 1) {
                Benchmark.consume(HTTP.Client.Streaming.network(timeout: .seconds(5)))
            }
            Self.record("HTTP.Client.Streaming.network(timeout:clock:)", expected: 1) {
                Benchmark.consume(HTTP.Client.Streaming.network(timeout: .seconds(5), clock: ContinuousClock()))
            }
        }
    }
#endif
