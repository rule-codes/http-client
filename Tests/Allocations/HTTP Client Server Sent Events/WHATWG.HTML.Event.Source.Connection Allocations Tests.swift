#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import HTTP
    import HTTP_Client
    import HTTP_Client_Server_Sent_Events
    import IETF_RFC_9110
    import Testing
    import WHATWG_HTML
    import WHATWG_HTML_Server_Sent_Events

    extension Allocations {
        static let events = HTTP.Client.Streaming.answered { _ in
            IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>(
                status: .ok,
                headers: [IETF.RFC.`9110`.Field(name: .contentType, value: .init(unchecked: "text/event-stream"))],
                content: HTTP.Client.Body(chunks: [])
            )
        }
        static let subscriber = HTTP.Client(streaming: events)
        static let subscription = IETF.RFC.`9110`.Message.Request<[Byte]>(
            method: .get,
            target: IETF.RFC.`9110`.Target(unchecked: "/a")
        )

        static let connection = WHATWG.HTML.Event.Source.Connection(over: subscriber, subscription)

        // CEILING: A connection holds its clock behind `Clock.Any`, whose closures are these allocations.
        @Test
        func `connections`() {
            Self.record("WHATWG.HTML.Event.Source.Connection.init(over:_:from:following:pause:silence:clock:random:)", expected: 3) {
                Benchmark.consume(WHATWG.HTML.Event.Source.Connection(over: Self.subscriber, Self.subscription))
            }
        }

        // CEILING: Opening adds the source's fields to the request, sends it, reads the response's head and makes
        // the reader of its body.
        @Test(.timeLimit(.minutes(1)))
        func `opening a connection`() {
            Self.record("WHATWG.HTML.Event.Source.Connection.Iterator.next()", expected: 11) {
                var iterator = Self.connection.makeAsyncIterator()
                do { Benchmark.consume(try await iterator.next()) } catch {}
            }
        }
    }
#endif
