#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_3986
    import IETF_RFC_6750
    import IETF_RFC_7617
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

        // CEILING: A client holds closures, and a streaming holds two: the one that sends and the one that uploads
        // a body. A wrapper holds what it adds to every request in the closures of the client it returns.
        // It also holds the client as it was, for an address of another host, and `origin` the origins it answers for.
        @Test
        func `building clients`() throws {
            let origin = try IETF.RFC.`3986`.URI("https://example.com/")
            Self.record("HTTP.Client.init(send:streaming:)", expected: 0) {
                Benchmark.consume(HTTP.Client(send: { _ in Response(status: .ok) }, streaming: Self.streaming))
            }
            Self.record("HTTP.Client.init(send:)", expected: 2) {
                Benchmark.consume(HTTP.Client(send: { _ in Response(status: .ok) }))
            }
            Self.record("HTTP.Client.init(streaming:)", expected: 1) {
                Benchmark.consume(HTTP.Client(streaming: Self.streaming))
            }
            Self.record("HTTP.Client.answered(by:)", expected: 3) {
                Benchmark.consume(HTTP.Client.answered { _ in Response(status: .ok) })
            }
            Self.record("HTTP.Client.Streaming.init(send:)", expected: 1) {
                Benchmark.consume(
                    HTTP.Client.Streaming { _ in IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>(status: .ok) }
                )
            }
            Self.record("HTTP.Client.Streaming.answered(by:)", expected: 2) {
                Benchmark.consume(
                    HTTP.Client.Streaming.answered { _ in IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>(status: .ok) }
                )
            }
            Self.record("HTTP.Client.prepared(by:)", expected: 4) {
                Benchmark.consume(Self.client.prepared { $0 })
            }
            Self.record("HTTP.Client.prepared(knowing:)", expected: 4) {
                Benchmark.consume(Self.client.prepared(knowing: { request, _ in request }))
            }
            Self.record("HTTP.Client.authorized(wrapping:)", expected: 1) {
                Benchmark.consume(Self.client.authorized(wrapping: { $0 }))
            }
            Self.record("HTTP.Client.header(_:)", expected: 5) {
                Benchmark.consume(Self.client.header(Self.field))
            }
            Self.record("HTTP.Client.origin(_:and:prefix:)", expected: 7) {
                Benchmark.consume(Self.client.origin(origin))
            }
            let token = try IETF.RFC.`6750`.Bearer(token: "token")
            Self.record("HTTP.Client.bearer(_:)", expected: 5) {
                do { Benchmark.consume(try Self.client.bearer(token)) } catch {}
            }
            Self.record("HTTP.Client.bearer(token:)", expected: 5) {
                do { Benchmark.consume(try Self.client.bearer(token: "token")) } catch {}
            }
        }

        @Test
        func `bodies and readers`() {
            Self.record("HTTP.Client.Body.init(chunks:)", expected: 0) {
                Benchmark.consume(HTTP.Client.Body(chunks: Self.chunks))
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

        struct Chunks: AsyncSequence, Sendable {
            struct AsyncIterator: AsyncIteratorProtocol {
                mutating func next() async throws(HTTP.Client.Error) -> [Byte]? { nil }
            }

            func makeAsyncIterator() -> AsyncIterator { AsyncIterator() }
        }

        static let failing = Chunks()
        static let finished = AsyncStream<[Byte]> { $0.finish() }

        // CEILING: A body holds the sequence it reads, in the one closure that makes its readers.
        @Test
        func `bodies over a sequence`() {
            Self.record(
                "HTTP.Client.Body.init(_: Chunks) where Chunks.Element == [Byte], Chunks.Failure == HTTP.Client.Error, Chunks: AsyncSequence & Sendable",
                expected: 1
            ) {
                Benchmark.consume(HTTP.Client.Body(Self.failing))
            }
            Self.record(
                "HTTP.Client.Body.init(_: Chunks) where Chunks.Element == [Byte], Chunks.Failure == Never, Chunks: AsyncSequence & Sendable",
                expected: 1
            ) {
                Benchmark.consume(HTTP.Client.Body(Self.finished))
            }
        }

        static let counter = HTTP.Client.Counter()

        // CEILING: A wrapping client holds closures. `counting` holds one over the counter and the client it sends
        // over, and two for the streaming derived from it. `basic` holds three, as every `prepared` client does, and
        // the other three make the header value from the credentials.
        @Test
        func `wrapping clients`() throws {
            let credentials = try IETF.RFC.`7617`.Basic(userID: "user", password: "password")
            Self.record("HTTP.Client.Counter.counting(_:)", expected: 3) {
                Benchmark.consume(Self.counter.counting(Self.client))
            }
            Self.record("HTTP.Client.basic(_:)", expected: 7) {
                do { Benchmark.consume(try Self.client.basic(credentials)) } catch {}
            }
        }

        // CEILING: One allocation is the array of addresses that the answer returns. The rest is memory that the
        // runtime takes for the frames of the async calls.
        @Test(.timeLimit(.minutes(1)))
        func `following`() throws {
            let request = Request(method: .get, target: .resource(try IETF.RFC.`3986`.URI("https://example.com/a")))
            let redirect = HTTP.Client.Redirect(limit: 1)
            Self.record("HTTP.Client.send(_:following:)", expected: 3) {
                do { Benchmark.consume(try await Self.client.send(request, following: redirect)) } catch {}
            }
            Self.record("HTTP.Client.stream(_:following:)", expected: 3) {
                do { Benchmark.consume(try await Self.streamed.stream(request, following: redirect)) } catch {}
            }
        }

        static let streamed = HTTP.Client(streaming: streaming)

        @Test(.timeLimit(.minutes(1)))
        func `sending`() {
            Self.record("HTTP.Client.send(_:)", expected: 1) {
                do { Benchmark.consume(try await Self.client.send(Self.request)) } catch {}
            }
            Self.record("HTTP.Client.stream(_:)", expected: 1) {
                do { Benchmark.consume(try await Self.client.stream(Self.request)) } catch {}
            }
        }

        static let upload = IETF.RFC.`9110`.Message.Request<HTTP.Client.Body>(
            method: .put,
            target: IETF.RFC.`9110`.Target(unchecked: "/a")
        )

        // CEILING: A client made from a send function uploads through the same send as `stream(_:)`, with its one allocation.
        @Test(.timeLimit(.minutes(1)))
        func `uploading`() {
            Self.record("HTTP.Client.stream(uploading:)", expected: 1) {
                do { Benchmark.consume(try await Self.client.stream(uploading: Self.upload)) } catch {}
            }
        }
    }
#endif
