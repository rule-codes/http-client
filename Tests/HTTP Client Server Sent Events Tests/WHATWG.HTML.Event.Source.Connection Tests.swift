#if ServerSentEvents
    import Byte
    import Cardinal
    import Clock_Concurrency
    import HTTP
    import HTTP_Client
    import HTTP_Client_Server_Sent_Events
    import IETF_RFC_9110
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing
    import WHATWG_HTML
    import WHATWG_HTML_Server_Sent_Events

    private struct Ending: Clock.`Protocol` {
        struct Instant: InstantProtocol {
            let offset: Swift.Duration

            func advanced(by duration: Swift.Duration) -> Self { Self(offset: offset + duration) }

            func duration(to other: Self) -> Swift.Duration { other.offset - offset }

            static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
        }

        let now = Instant(offset: Swift.Duration(attoseconds: .max) - .seconds(1))
        let minimumResolution = Swift.Duration.zero

        func sleep(until deadline: Instant, tolerance: Swift.Duration?) async throws { throw CancellationError() }
    }

    @Suite(.hang) struct `WHATWG.HTML.Event.Source.Connection Tests` {}

    extension `WHATWG.HTML.Event.Source.Connection Tests` {
        typealias Connection = WHATWG.HTML.Event.Source.Connection

        typealias Source = WHATWG.HTML.Event.Source

        typealias Request = IETF.RFC.`9110`.Message.Request<[Byte]>

        typealias Response = IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>

        typealias Headers = IETF.RFC.`9110`.Message.Headers

        final class Server: Sendable {
            // SAFETY: a Mutex, not an actor: it guards only short changes of this record, none across an await; no atomic holds a collection.
            let record: Mutex<(answers: [Result<Response, HTTP.Client.Error>], requests: [Request])>

            init(_ answers: [Result<Response, HTTP.Client.Error>]) {
                self.record = Mutex((answers, []))
            }

            var requests: [Request] { record.withLock { $0.requests } }

            var client: HTTP.Client {
                HTTP.Client(
                    streaming: HTTP.Client.Streaming { request throws(HTTP.Client.Error) in
                        let answer = self.record.withLock { record in
                            record.requests.append(request)
                            return record.answers.count > 1 ? record.answers.removeFirst() : record.answers[0]
                        }
                        return try answer.get()
                    }
                )
            }
        }

        struct Seeded: RandomNumberGenerator {
            var state: UInt64

            mutating func next() -> UInt64 {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return state
            }
        }

        static let headers: Headers = [IETF.RFC.`9110`.Field(name: .contentType, value: .init(unchecked: "text/event-stream"))]

        static let request = Request(method: .get, target: IETF.RFC.`9110`.Target(unchecked: "https://example.com/events"))

        static let steady = Connection.Pause(ceiling: .seconds(20), jitter: 0, reset: .seconds(60))

        static let gone: Result<Response, HTTP.Client.Error> = .success(Response(status: .noContent))

        static func stream(_ chunks: String...) -> Result<Response, HTTP.Client.Error> {
            answer(HTTP.Client.Body(chunks: chunks.map { [Byte](utf8: $0) }))
        }

        static func answer(_ body: HTTP.Client.Body) -> Result<Response, HTTP.Client.Error> {
            .success(Response(status: .ok, headers: headers, content: body))
        }

        static func updates(_ connection: Connection) async throws(Connection.Error) -> [Connection.Update] {
            var updates: [Connection.Update] = []
            for try await update in connection { updates.append(update) }
            return updates
        }

        static func pauses(_ connection: Connection) async throws(Connection.Error) -> [Duration] {
            try await updates(connection).compactMap { update in
                guard case .reconnecting(let delay, _) = update else { return nil }
                return delay
            }
        }
    }

    extension `WHATWG.HTML.Event.Source.Connection Tests` {
        @Test func `a connection opens, gives events and comments, reconnects after the retry time from the last ID, and stops at 204`() async throws {
            let server = Server([
                Self.stream(": hi\n\nretry: 250\nid: 1\nda", "ta: a\n\nid: 2\ndata: cut"),
                Self.stream("data: b\n\n"),
                Self.gone,
            ])
            let clock = Clock.Immediate()
            let start = clock.now
            let updates = try await Self.updates(Connection(over: server.client, Self.request, pause: Self.steady, clock: clock))
            let expected: [Connection.Update] =
                [
                    .opened(Self.headers),
                    .comment(" hi"),
                    .event(.init(type: .message, data: "a", id: "1", retry: 250)),
                    .reconnecting(after: .milliseconds(250), because: .ended),
                    .opened(Self.headers),
                    .event(.init(type: .message, data: "b", id: "1")),
                    .reconnecting(after: .milliseconds(500), because: .ended),
                ]
            #expect(updates == expected)
            #expect(start.duration(to: clock.now) == .milliseconds(750))
            #expect(server.requests.map { $0.headers[.lastEventID].map(\.text) } == [[], ["1"], ["1"]])
            #expect(server.requests.allSatisfy { $0.headers[.accept].map(\.text) == ["text/event-stream"] })
        }

        @Test func `a request keeps its method, its content and its own headers at each connection`() async throws {
            let server = Server([Self.stream(), Self.gone])
            var request = Self.request
            request.method = .post
            request.content = [Byte](utf8: "question")
            request.headers.append(.init(name: .authorization, value: .init(unchecked: "Bearer a")))
            _ = try await Self.updates(Connection(over: server.client, request, clock: Clock.Immediate()))
            #expect(server.requests.count == 2)
            for sent in server.requests {
                #expect(sent.method == .post)
                #expect(sent.content == request.content)
                #expect(sent.headers[.authorization].count == 1)
            }
        }

        @Test func `a connection resumes from the source it is given, and the iterator tells its state`() async throws {
            let server = Server([Self.stream("id: 9\ndata: a\n\n"), Self.gone])
            let source = Source(reconnectionTime: .seconds(1), lastEventID: "8")
            var iterator = Connection(over: server.client, Self.request, from: source, clock: Clock.Immediate()).makeAsyncIterator()
            #expect(iterator.source.state == .connecting)
            #expect(try await iterator.next() == .opened(Self.headers))
            #expect(iterator.source.state == .open)
            _ = try await iterator.next()
            #expect(iterator.source.lastEventID == "9")
            _ = try await iterator.next()
            #expect(iterator.source.state == .connecting)
            #expect(try await iterator.next() == nil)
            #expect(iterator.source.state == .closed)
            #expect(try await iterator.next() == nil)
            #expect(server.requests.map { $0.headers[.lastEventID].map(\.text) } == [["8"], ["9"]])
        }

        @Test func `a wrong status or type fails the connection and is not tried again`() async {
            let missing = Server([.success(Response(status: .notFound))])
            await #expect(throws: Connection.Error.refused(.status(.notFound))) {
                try await Self.updates(Connection(over: missing.client, Self.request, clock: Clock.Immediate()))
            }
            #expect(missing.requests.count == 1)
            let page = Server([.success(Response(status: .ok))])
            await #expect(throws: Connection.Error.refused(.contentType(nil))) {
                try await Self.updates(Connection(over: page.client, Self.request, clock: Clock.Immediate()))
            }
            #expect(page.requests.count == 1)
        }

        @Test func `a request that no attempt can send fails the connection`() async {
            let server = Server([.failure(.malformed)])
            await #expect(throws: Connection.Error.failed(.client(.malformed))) {
                try await Self.updates(Connection(over: server.client, Self.request, clock: Clock.Immediate()))
            }
            #expect(server.requests.count == 1)
        }
    }

    extension `WHATWG.HTML.Event.Source.Connection Tests` {
        @Test func `the pause doubles with each failure up to the ceiling`() async throws {
            let server = Server(Array(repeating: .failure(.unreachable), count: 5) + [Self.gone])
            let pauses = try await Self.pauses(Connection(over: server.client, Self.request, pause: Self.steady, clock: Clock.Immediate()))
            #expect(pauses == [.seconds(3), .seconds(6), .seconds(12), .seconds(20), .seconds(20)])
        }

        @Test func `a connection that stayed open long enough starts the pauses again, and a shorter one does not`() async throws {
            let clock = Clock.Immediate()
            let lasting: @Sendable (Duration) -> Result<Response, HTTP.Client.Error> = { duration in
                Self.answer(
                    HTTP.Client.Body {
                        HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                            do { try await clock.sleep(for: duration) } catch { throw .interrupted }
                            return nil
                        }
                    }
                )
            }
            let server = Server([.failure(.unreachable), lasting(.seconds(59)), lasting(.seconds(60)), .failure(.unreachable), Self.gone])
            let pauses = try await Self.pauses(Connection(over: server.client, Self.request, pause: Self.steady, clock: clock))
            #expect(pauses == [.seconds(3), .seconds(6), .seconds(3), .seconds(6)])
        }

        @Test func `by default only an attempt that fails makes the pause grow`() async throws {
            let server = Server([Self.stream(), Self.stream(), .failure(.unreachable), Self.stream(), Self.gone])
            let pauses = try await Self.pauses(
                Connection(over: server.client, Self.request, pause: Connection.Pause(jitter: 0), clock: Clock.Immediate())
            )
            #expect(pauses == [.seconds(3), .seconds(3), .seconds(6), .seconds(3)])
        }

        @Test func `a pause lies between the grown time and that time with its jitter`() {
            var random = Seeded(state: 1)
            let pause = Connection.Pause(ceiling: .seconds(20), jitter: 0.5)
            var delays: Set<Duration> = []
            for _ in 0..<100 {
                let delay = pause.delay(from: .seconds(3), after: 2, using: &random)
                #expect(delay >= .seconds(6) && delay <= .seconds(9))
                delays.insert(delay)
            }
            #expect(delays.count > 1)
        }

        @Test func `a reconnection time of zero reconnects at once and grows, and one above the ceiling is kept`() {
            var random = Seeded(state: 1)
            #expect(Self.steady.delay(from: .zero, after: 1, using: &random) == .zero)
            #expect(Self.steady.delay(from: .zero, after: 3, using: &random) == .milliseconds(4))
            #expect(Self.steady.delay(from: .seconds(3600), after: 1, using: &random) == .seconds(3600))
            #expect(Self.steady.delay(from: .seconds(3600), after: 9, using: &random) == .seconds(3600))
        }
    }

    extension `WHATWG.HTML.Event.Source.Connection Tests` {
        @Test(arguments: [Double.nan, -1, 0]) func `a jitter that is no share of the pause adds nothing`(jitter: Double) {
            var random = Seeded(state: 1)
            let pause = Connection.Pause(ceiling: .seconds(20), jitter: jitter)
            #expect(pause.delay(from: .seconds(3), after: 2, using: &random) == .seconds(6))
        }

        @Test func `a jitter above 1 adds at most the pause itself`() {
            var random = Seeded(state: 1)
            let pause = Connection.Pause(ceiling: .seconds(20), jitter: .infinity)
            for _ in 0..<100 {
                let delay = pause.delay(from: .seconds(3), after: 2, using: &random)
                #expect(delay >= .seconds(6) && delay <= .seconds(12))
            }
        }

        @Test(arguments: [Cardinal.one, Cardinal(2)]) func `the longest reconnection time is kept, and a negative one is none`(strikes: Cardinal) {
            var random = Seeded(state: 1)
            let longest = Duration(attoseconds: .max)
            let pause = Connection.Pause(jitter: 1)
            #expect(pause.delay(from: longest, after: strikes, using: &random) == longest)
            #expect(pause.delay(from: Duration(attoseconds: .min), after: .one, using: &random) == .zero)
        }

        @Test func `a reconnection time and a limit on silence that no clock can name do not stop the connection`() async throws {
            let server = Server([.failure(.unreachable), Self.stream("retry: 9223372036854775807\n\n"), Self.gone])
            let clock = Clock.Immediate()
            let source = Source(reconnectionTime: Duration(attoseconds: .max))
            let connection = Connection(over: server.client, Self.request, from: source, pause: Self.steady, silence: Duration(attoseconds: .max), clock: clock)
            let pauses = try await Self.pauses(connection)
            #expect(pauses == [Duration(attoseconds: .max), .milliseconds(Int64.max)])
        }
    }

    extension `WHATWG.HTML.Event.Source.Connection Tests` {
        static func pass(_ clock: Clock.Test) async {
            while !Task.isCancelled {
                await clock.advance(by: .seconds(1))
            }
        }

        @Test func `a stream that stays silent past the limit is reconnected`() async throws {
            let clock = Clock.Test()
            let body = HTTP.Client.Body {
                HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                    await Self.pass(clock)
                    throw .interrupted
                }
            }
            let connection = Connection(over: Server([Self.answer(body)]).client, Self.request, pause: Self.steady, silence: .seconds(10), clock: clock)
            var iterator = connection.makeAsyncIterator()
            #expect(try await iterator.next() == .opened(Self.headers))
            #expect(try await iterator.next() == .reconnecting(after: .seconds(3), because: .silent))
        }

        @Test func `a server that does not answer within the limit on silence counts as silent`() async throws {
            let clock = Clock.Test()
            let client = HTTP.Client(
                streaming: HTTP.Client.Streaming { _ throws(HTTP.Client.Error) in
                    await Self.pass(clock)
                    throw .interrupted
                }
            )
            var iterator = Connection(over: client, Self.request, pause: Self.steady, silence: .seconds(10), clock: clock).makeAsyncIterator()
            #expect(try await iterator.next() == .reconnecting(after: .seconds(3), because: .silent))
        }

        @Test func `the limit on silence starts again at each piece, a comment included`() async throws {
            let clock = Clock.Test()
            let body = HTTP.Client.Body {
                var rest = 4
                return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                    guard rest > 0 else { return nil }
                    rest -= 1
                    await clock.advance(by: .seconds(9))
                    return [Byte](utf8: ":\n")
                }
            }
            let connection = Connection(over: Server([Self.answer(body)]).client, Self.request, pause: Self.steady, silence: .seconds(10), clock: clock)
            var iterator = connection.makeAsyncIterator()
            var updates: [Connection.Update?] = []
            for _ in 0..<6 { updates.append(try await iterator.next()) }
            #expect(updates.first == .opened(Self.headers))
            #expect(updates[1...4].allSatisfy { $0 == .comment("") })
            #expect(updates.last == .reconnecting(after: .seconds(3), because: .ended))
        }

        @Test func `a stream that breaks is reconnected because of its failure, with a limit on silence and without`() async throws {
            let broken = HTTP.Client.Body { HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in throw .interrupted } }
            for silence: Duration? in [nil, .seconds(10)] {
                let connection = Connection(
                    over: Server([Self.answer(broken)]).client,
                    Self.request,
                    pause: Self.steady,
                    silence: silence,
                    clock: Clock.Test()
                )
                var iterator = connection.makeAsyncIterator()
                #expect(try await iterator.next() == .opened(Self.headers))
                #expect(try await iterator.next() == .reconnecting(after: .seconds(3), because: .failed(.interrupted)))
            }
        }

        @Test func `a connection that failed stays closed`() async throws {
            let server = Server([.failure(.malformed)])
            var iterator = Connection(over: server.client, Self.request, clock: Clock.Immediate()).makeAsyncIterator()
            await #expect(throws: Connection.Error.failed(.client(.malformed))) { _ = try await iterator.next() }
            #expect(iterator.source.state == .closed)
            #expect(try await iterator.next() == nil)
            #expect(server.requests.count == 1)
        }

        @Test func `a limit on silence of a century is none`() async throws {
            let broken = HTTP.Client.Body { HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in throw .interrupted } }
            let server = Server([Self.answer(broken), Self.gone])
            let connection = Connection(over: server.client, Self.request, pause: Self.steady, silence: HTTP.Client.century, clock: Clock.Immediate())
            #expect(try await Self.updates(connection).last == .reconnecting(after: .seconds(3), because: .failed(.interrupted)))
        }

        private static func reconnected(after time: Duration) async throws -> [Connection.Update] {
            let source = Source(reconnectionTime: time)
            var iterator = Connection(over: Server([stream()]).client, request, from: source, pause: steady, clock: Ending()).makeAsyncIterator()
            var updates: [Connection.Update] = []
            do throws(Connection.Error) {
                while let update = try await iterator.next() { updates.append(update) }
            } catch {
                #expect(error == .cancelled)
            }
            return updates
        }

        @Test func `a pause may end at the last instant of its clock, and no later`() async throws {
            #expect(try await Self.reconnected(after: .seconds(1)).last == .reconnecting(after: .seconds(1), because: .ended))
            await #expect(processExitsWith: .failure) { _ = try await Self.reconnected(after: .seconds(1) + Swift.Duration(attoseconds: 1)) }
        }

        private static func opened(silence: Duration) async throws -> Connection.Update? {
            var iterator = Connection(over: Server([stream()]).client, request, pause: steady, silence: silence, clock: Ending()).makeAsyncIterator()
            return try await iterator.next()
        }

        @Test func `a limit on silence may end at the last instant of its clock, and no later`() async throws {
            #expect(try await Self.opened(silence: .seconds(1)) == .opened(Self.headers))
            await #expect(processExitsWith: .failure) { _ = try await Self.opened(silence: .seconds(1) + Swift.Duration(attoseconds: 1)) }
        }

        @Test func `an event stream without content has ended`() async throws {
            let server = Server([.success(Response(status: .ok, headers: Self.headers)), Self.gone])
            let updates = try await Self.updates(Connection(over: server.client, Self.request, pause: Self.steady, clock: Clock.Immediate()))
            #expect(updates == [.opened(Self.headers), .reconnecting(after: .seconds(3), because: .ended)])
        }

        @Test func `a cancelled task ends the connection while it waits and while it reads`() async throws {
            let waiting = Server([.failure(.unreachable)])
            let (chunks, chunk) = AsyncStream<[Byte]>.makeStream()
            defer { chunk.finish() }
            let reading = Server([Self.answer(HTTP.Client.Body(chunks))])
            for server in [waiting, reading] {
                let (begun, begin) = AsyncStream<Void>.makeStream()
                let task = Task {
                    for try await _ in Connection(over: server.client, Self.request, clock: Clock.Test()) { begin.yield() }
                }
                for await _ in begun { break }
                task.cancel()
                await #expect(throws: Connection.Error.cancelled) { try await task.value }
                #expect(server.requests.count == 1)
            }
        }

        @Test func `a redirect is followed when a policy is given, and refused without one`() async throws {
            let other = IETF.RFC.`9110`.Target(unchecked: "https://example.com/other")
            let moved = Response(status: .temporaryRedirect, headers: [.init(name: .location, value: .init(unchecked: "/other"))])
            let server = Server([.success(moved), Self.stream("data: a\n\n"), .success(moved), Self.gone])
            let updates = try await Self.updates(
                Connection(over: server.client, Self.request, following: HTTP.Client.Redirect(limit: 3), clock: Clock.Immediate())
            )
            #expect(updates.contains(.event(.init(type: .message, data: "a"))))
            #expect(server.requests.map(\.target) == [Self.request.target, other, Self.request.target, other])
            let plain = Server([.success(moved)])
            await #expect(throws: Connection.Error.refused(.status(.temporaryRedirect))) {
                try await Self.updates(Connection(over: plain.client, Self.request, clock: Clock.Immediate()))
            }
            let away = Server([
                .success(Response(status: .found, headers: [.init(name: .location, value: .init(unchecked: "https://example.org/"))]))
            ])
            await #expect(throws: Connection.Error.self) {
                try await Self.updates(
                    Connection(over: away.client, Self.request, following: HTTP.Client.Redirect(limit: 3), clock: Clock.Immediate())
                )
            }
            #expect(away.requests.count == 1)
        }
    }
#endif
