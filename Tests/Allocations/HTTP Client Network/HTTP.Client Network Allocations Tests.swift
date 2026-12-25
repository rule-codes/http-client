#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Cardinal
    import HTTP
    import HTTP_Client
    import HTTP_Client_Network
    import IP_Address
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
            // CEILING: A client holds closures: one over the address it connects to and one for the streaming derived
            // from it, as `network(limit:timeout:)` does.
            let address = IP.Address.v4(IETF.RFC.`791`.IPv4.Address(rawValue: 0x7F00_0001))
            Self.record("HTTP.Client.network(at:limit:timeout:)", expected: 2) {
                Benchmark.consume(HTTP.Client.network(at: address, limit: Cardinal(1024), timeout: .seconds(5)))
            }
            Self.record("HTTP.Client.network(at:limit:timeout:clock:)", expected: 2) {
                Benchmark.consume(
                    HTTP.Client.network(at: address, limit: Cardinal(1024), timeout: .seconds(5), clock: ContinuousClock())
                )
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
