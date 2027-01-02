#if Interface
    import Async_Sequence
    import Byte
    import HTTP
    import HTTP_Client
    import HTTP_Client_Interface
    import HTTP_Router
    import HTTP_Router_Interface
    import IETF_RFC_3986
    import IETF_RFC_6750
    import IETF_RFC_9110
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing
    import WHATWG_HTML
    import WHATWG_HTML_Server_Sent_Events

    extension HTTP.Client {
        @Suite struct Transport {}
    }

    extension HTTP.Client.Transport {
        @Suite struct Integration {

            static let stored = [Depot.Parcel(id: "p1", label: "books", weight: 3)]

            final class Seen: Sendable {
                // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
                let requests = Mutex<[HTTP.Router.Request]>([])

                var all: [HTTP.Router.Request] { requests.withLock { $0 } }
            }

            static func depot(seen: Seen = Seen()) -> Depot.API {
                let implementation = Depot.API.holding(stored)
                return Depot.API(
                    over: HTTP.Client.answered { request in
                        seen.requests.withLock { $0.append(request) }
                        return await HTTP.answer(request, with: implementation)
                    }
                )
            }

            @Test(.hang) func `a POST with a form body and a header runs over the client`() async throws {
                let seen = Seen()
                let parcel = try await Self.depot(seen: seen).parcels.create(.init(label: "tea", weight: 2), key: "k7")
                #expect(parcel == Depot.Parcel(id: "k7", label: "tea", weight: 2))
                #expect(seen.all.map(\.method) == [.post])
                #expect(seen.all.map(\.target.reference) == ["/parcels"])
                #expect(seen.all.map { text($0.content) } == ["label=tea&weight=2"])
                #expect(seen.all.map { $0.headers[.idempotencyKey].map(\.text) } == [["k7"]])
            }

            @Test(.hang) func `a GET with a typed segment and a query runs over the client`() async throws {
                let seen = Seen()
                let parcel = try await Self.depot(seen: seen).parcels.retrieve(id: "p1", expand: ["label"])
                #expect(parcel == Depot.Parcel(id: "p1", label: "books (expanded)", weight: 3))
                #expect(seen.all.map(\.target.reference) == ["/parcels/p1?expand%5B0%5D=label"])
            }

            @Test(.hang) func `an operation without output and an operation of the parent run over the client`() async throws {
                let depot = Self.depot()
                try await depot.parcels.cancel(id: "p1")
                try await depot.ping()
            }

            @Test(.hang) func `a refusal of the implementation is the failure of the call`() async throws {
                let depot = Self.depot()
                await #expect(throws: Depot.Failure.refused(404, "no parcel p9")) { try await depot.parcels.cancel(id: "p9") }
                await #expect(throws: Depot.Failure.refused(422, "weight")) {
                    _ = try await depot.parcels.create(.init(label: "air", weight: 0), key: nil)
                }
            }

            @Test(.hang) func `an error of the client is the unreachable failure of the interface`() async throws {
                let depot = Depot.API(over: HTTP.Client { _ throws(HTTP.Client.Error) in throw .unreachable })
                await #expect(throws: Depot.Failure.offline) { try await depot.ping() }
                await #expect(throws: Depot.Failure.offline) { _ = try await depot.parcels.track(id: "p1") }
            }

            @Test(.hang) func `a streamed operation over the answering function is read as its events`() async throws {
                var events: [WHATWG.HTML.Event.Stream.Event] = []
                for try await event in try await Self.depot().parcels.track(id: "p1") {
                    events.append(event)
                }
                #expect(events.map(\.data) == ["p1 at the depot", "p1 on the van"])
                #expect(events.map(\.type?.rawValue) == ["sorted", "message"])
                #expect(events.map(\.id?.rawValue) == ["1", "2"])
            }

            @Test(.hang) func `a streamed answer is read chunk by chunk: an event is read before the next chunk exists`() async throws {
                let (chunks, feed) = AsyncStream<[Byte]>.makeStream()
                let client = HTTP.Client(
                    streaming: .answered { _ in
                        IETF.RFC.`9110`.Message.Response(status: .ok, content: HTTP.Client.Body(chunks))
                    }
                )
                var events = try await Depot.API(over: client).parcels.track(id: "p1").makeAsyncIterator()
                feed.yield(bytes("data: fir"))
                feed.yield(bytes("st\n\n"))
                #expect(try await events.next()?.data == "first")
                feed.yield(bytes("data: second\n\ndata: third\n\n"))
                #expect(try await events.next()?.data == "second")
                #expect(try await events.next()?.data == "third")
                feed.finish()
                #expect(try await events.next() == nil)
            }

            @Test(.hang) func `a stream that breaks ends the events with the failure of the interface`() async throws {
                let client = HTTP.Client(
                    streaming: .answered { _ in
                        IETF.RFC.`9110`.Message.Response(
                            status: .ok,
                            content: HTTP.Client.Body {
                                var sent = false
                                return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                                    guard sent else {
                                        sent = true
                                        return bytes("data: one\n\n")
                                    }
                                    throw .interrupted
                                }
                            }
                        )
                    }
                )
                var events = try await Depot.API(over: client).parcels.track(id: "p1").makeAsyncIterator()
                #expect(try await events.next()?.data == "one")
                await #expect(throws: Depot.Failure.offline) { _ = try await events.next() }
            }

            static func echoing() -> HTTP.Client {
                HTTP.Client(
                    streaming: HTTP.Client.Streaming(
                        send: { _ throws(HTTP.Client.Error) in throw .unreachable },
                        upload: { request throws(HTTP.Client.Error) in IETF.RFC.`9110`.Message.Response(status: .ok, content: request.content) }
                    )
                )
            }

            static func upload(
                _ content: Async.Sequence.Witness<[Byte], HTTP.Router.Error>
            ) -> HTTP.Message.Request<Async.Sequence.Witness<[Byte], HTTP.Router.Error>> {
                .init(method: .post, target: .init(unchecked: "/"), content: content)
            }

            @Test(.hang) func `an upload of an interface is sent and answered piece by piece`() async throws {
                let (pieces, piece) = AsyncStream<[Byte]>.makeStream()
                let content = Async.Sequence.Witness<[Byte], HTTP.Router.Error> {
                    var iterator = pieces.makeAsyncIterator()
                    return .init { () async throws(HTTP.Router.Error) -> [Byte]? in await iterator.next(isolation: #isolation) }
                }
                var answers = try #require(try await Self.echoing().stream(uploading: Self.upload(content)).content).makeAsyncIterator()
                for text in ["one", "two"] {
                    piece.yield(bytes(text))
                    #expect(try await answers.next() == bytes(text))
                }
                piece.finish()
                #expect(try await answers.next() == nil)
            }

            @Test(.hang) func `an upload whose piece cannot be written is malformed`() async throws {
                let content = Async.Sequence.Witness<[Byte], HTTP.Router.Error> { .init { () async throws(HTTP.Router.Error) -> [Byte]? in throw .unprintable } }
                var answers = try #require(try await Self.echoing().stream(uploading: Self.upload(content)).content).makeAsyncIterator()
                await #expect(throws: HTTP.Client.Error.malformed) { _ = try await answers.next() }
            }

            @Test(.hang) func `a request addressed to another origin goes without the client's key`() async throws {
                let seen = Seen()
                let client = try HTTP.Client.answered { request in
                    seen.requests.withLock { $0.append(request) }
                    return IETF.RFC.`9110`.Message.Response(status: .ok)
                }
                .origin(try IETF.RFC.`3986`.URI("https://depot.example.com"))
                .bearer(try IETF.RFC.`6750`.Bearer(token: "t0ken"))
                let elsewhere = HTTP.Router.Request(method: .get, target: .resource(try IETF.RFC.`3986`.URI("https://elsewhere.example.org/a")))
                _ = try await client.addressed(elsewhere).send(elsewhere)
                let own = HTTP.Router.Request(method: .get, target: .init(unchecked: "/a"))
                _ = try await client.addressed(own).send(own)
                #expect(seen.all.map { $0.headers[.authorization].map(\.text) } == [[], ["Bearer t0ken"]])
            }

            @Test(.hang) func `the wrappers apply to an interface: origin and bearer token reach the answering function`() async throws {
                let seen = Seen()
                let implementation = Depot.API.holding(Self.stored)
                let client = try HTTP.Client.answered { request in
                    seen.requests.withLock { $0.append(request) }
                    var local = request
                    local.target = .init(unchecked: request.target.path.map { "\($0)" } ?? "/")
                    return await HTTP.answer(local, with: implementation)
                }
                .bearer(try IETF.RFC.`6750`.Bearer(token: "t0ken"))
                .origin(try IETF.RFC.`3986`.URI("https://depot.example.com"))
                try await Depot.API(over: client).ping()
                #expect(seen.all.map(\.target.reference) == ["https://depot.example.com/ping"])
                #expect(seen.all.map { $0.headers[.authorization].map(\.text) } == [["Bearer t0ken"]])
            }
        }
    }
#endif
