#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import Domain_Name_System
    import HTTP
    import HTTP_Client
    import HTTP_Client_Public
    import IANA_Media_Types
    import IETF_RFC_3986
    import IETF_RFC_9110
    import IP_Address
    import Testing

    extension Allocations {
        struct Resolver: DNS.Resolver.`Protocol` {
            func resolve(_ query: DNS.Query) async throws(Never) -> [IP.Address] {
                [.v4(IETF.RFC.`791`.IPv4.Address(rawValue: 0x5DB8_D70E))]
            }
        }

        static let site = HTTP.Client.answered { _ in
            IETF.RFC.`9110`.Message.Response<[Byte]>(
                status: .ok,
                headers: [IETF.RFC.`9110`.Field(name: .contentType, value: .init(unchecked: "text/html"))],
                content: [Byte(bitPattern: 0x61)]
            )
        }
        static let fetcher = HTTP.Client.Public(connect: { _ in site }, resolver: Resolver(), redirects: 4, size: 64, media: [.html])

        @Test(.timeLimit(.minutes(1)))
        func `public fetches`() throws {
            let page = try IETF.RFC.`3986`.URI("https://example.com/")
            Self.record("HTTP.Client.Public.init(connect:resolver:redirects:size:media:)", expected: 1) {
                Benchmark.consume(
                    HTTP.Client.Public(connect: { _ in Self.site }, resolver: Resolver(), redirects: 4, size: 64, media: [.html])
                )
            }
            Self.record("HTTP.Client.Public.send(_:)", expected: 8) {
                do { Benchmark.consume(try await Self.fetcher.send(IETF.RFC.`9110`.Message.Request(method: .get, target: .resource(page)))) } catch {}
            }
            Self.record("HTTP.Client.Public.get(_:headers:)", expected: 22) {
                do { Benchmark.consume(try await Self.fetcher.get(page)) } catch {}
            }
        }
    }
#endif
