#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import Foundation
    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif
    import HTTP
    import HTTP_Client
    import HTTP_Client_Foundation_Integration
    import IETF_RFC_9110
    import Testing

    extension Allocations {
        // CEILING: A client holds the closures it sends over, one of them for uploading a body.
        @Test
        func `clients over a URL session`() {
            Self.record(
                "HTTP.Client.Streaming.foundation(relativeTo: URL?, session: URLSession, timeout: Duration?, redirects: HTTP.Client.Redirect.Follower, adjusting: (inout URLRequest) -> Void, failing: (any Swift.Error) -> Void)",
                expected: 2
            ) {
                Benchmark.consume(HTTP.Client.Streaming.foundation())
            }
            Self.record("HTTP.Client.foundation(relativeTo:session:timeout:redirects:adjusting:failing:)", expected: 3) {
                Benchmark.consume(HTTP.Client.foundation())
            }
        }

        // CEILING: Foundation allocates for the address and the fields of a request or a response.
        @Test
        func `requests and responses of Foundation`() throws {
            let request = IETF.RFC.`9110`.Message.Request<[Byte]>(
                method: .get,
                target: IETF.RFC.`9110`.Target(unchecked: "https://example.com/a")
            )
            let address = try #require(URL(string: "https://example.com/a"))
            let answer = try #require(HTTPURLResponse(url: address, statusCode: 200, httpVersion: nil, headerFields: [:]))
            Self.record("URLRequest.init(_:relativeTo:)", expected: 5) {
                do { Benchmark.consume(try URLRequest(request, relativeTo: nil)) } catch {}
            }
            Self.record("IETF.RFC.`9110`.Message.Response.init(_:content:)", expected: 0) {
                do {
                    Benchmark.consume(try IETF.RFC.`9110`.Message.Response<[Byte]>(answer, content: []))
                } catch {}
            }
        }
    }
#endif
