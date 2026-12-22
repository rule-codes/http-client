#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_3986
    import IETF_RFC_6750
    import IETF_RFC_9110
    import Testing

    extension Allocations {
        typealias Request = IETF.RFC.`9110`.Message.Request<[Byte]>
        typealias Response = IETF.RFC.`9110`.Message.Response<[Byte]>

        static let request = Request(method: .get, target: IETF.RFC.`9110`.Target(unchecked: "/a"))
        static let chunks: [[Byte]] = [[Byte(bitPattern: 0x61)]]
        static let client = HTTP.Client.answered { _ in Response(status: .ok) }
        static let streaming = HTTP.Client.Streaming.answered { _ in
            IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>(status: .ok)
        }
        static let field = IETF.RFC.`9110`.Field(name: .accept, value: .init(unchecked: "text/html"))

        @Test
        func `building clients`() throws {
            let origin = try IETF.RFC.`3986`.URI("https://example.com/")
            Self.record("HTTP.Client.init(send:streaming:)", expected: 0) {
                Benchmark.consume(HTTP.Client(send: { _ in Response(status: .ok) }, streaming: Self.streaming))
            }
            Self.record("HTTP.Client.init(send:)", expected: 1) {
                Benchmark.consume(HTTP.Client(send: { _ in Response(status: .ok) }))
            }
            Self.record("HTTP.Client.init(streaming:)", expected: 1) {
                Benchmark.consume(HTTP.Client(streaming: Self.streaming))
            }
            Self.record("HTTP.Client.answered(by:)", expected: 2) {
                Benchmark.consume(HTTP.Client.answered { _ in Response(status: .ok) })
            }
            Self.record("HTTP.Client.Streaming.init(send:)", expected: 0) {
                Benchmark.consume(
                    HTTP.Client.Streaming { _ in IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>(status: .ok) }
                )
            }
            Self.record("HTTP.Client.Streaming.answered(by:)", expected: 1) {
                Benchmark.consume(
                    HTTP.Client.Streaming.answered { _ in IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>(status: .ok) }
                )
            }
            Self.record("HTTP.Client.prepared(by:)", expected: 2) {
                Benchmark.consume(Self.client.prepared { $0 })
            }
            Self.record("HTTP.Client.header(_:)", expected: 3) {
                Benchmark.consume(Self.client.header(Self.field))
            }
            Self.record("HTTP.Client.origin(_:)", expected: 2) {
                Benchmark.consume(Self.client.origin(origin))
            }
            let token = try IETF.RFC.`6750`.Bearer(token: "token")
            Self.record("HTTP.Client.bearer(_:)", expected: 3) {
                do { Benchmark.consume(try Self.client.bearer(token)) } catch {}
            }
        }

        @Test
        func `bodies and readers`() {
            Self.record("HTTP.Client.Body.init(chunks:)", expected: 0) {
                Benchmark.consume(HTTP.Client.Body(chunks: Self.chunks))
            }
            Self.record("HTTP.Client.Body.init(_:)", expected: 3) {
                Benchmark.consume(HTTP.Client.Body(AsyncStream<[Byte]> { $0.finish() }))
            }
            Self.record("HTTP.Client.Reader.init(next:)", expected: 0) {
                Benchmark.consume(HTTP.Client.Reader { nil })
            }
            Self.record("HTTP.Client.Body.makeAsyncIterator()", expected: 1) {
                Benchmark.consume(HTTP.Client.Body(chunks: Self.chunks).makeAsyncIterator())
            }
            Self.record("HTTP.Client.Reader.next()", expected: 2) {
                var reader = HTTP.Client.Body(chunks: Self.chunks).makeAsyncIterator()
                do { Benchmark.consume(try await reader.next()) } catch {}
            }
        }

        @Test(.timeLimit(.minutes(1)))
        func `sending`() {
            Self.record("HTTP.Client.send(_:)", expected: 1) {
                do { Benchmark.consume(try await Self.client.send(Self.request)) } catch {}
            }
            Self.record("HTTP.Client.stream(_:)", expected: 1) {
                do { Benchmark.consume(try await Self.client.stream(Self.request)) } catch {}
            }
        }
    }
#endif
