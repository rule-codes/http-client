#if Throttle
    import Byte
    import Cardinal
    import Clock_Concurrency
    import Clock_Throttle
    import HTTP
    import HTTP_Client
    import HTTP_Client_Throttle
    import IETF_RFC_9110
    import Throttle
    import Synchronization
    import Testing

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

    extension HTTP.Client {
        @Suite struct Paced {}
    }

    extension HTTP.Client.Paced {
        typealias Request = IETF.RFC.`9110`.Message.Request<[Byte]>

        typealias Response = IETF.RFC.`9110`.Message.Response<[Byte]>

        final class Server: Sendable {
            // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
            let answers: Mutex<[Response]>

            let requests = Atomic<Int>(0)

            init(_ answers: [Response]) {
                self.answers = Mutex(answers)
            }

            var count: Int { requests.load(ordering: .sequentiallyConsistent) }

            var client: HTTP.Client {
                HTTP.Client.answered { _ in
                    self.requests.add(1, ordering: .sequentiallyConsistent)
                    return self.answers.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
                }
            }
        }

        static let ok = Response(status: .ok)

        static let busy = Response(status: 429)

        static let down = Response(status: 503)

        static func busy(retryAfter value: String, date: String? = nil) -> Response {
            var headers: IETF.RFC.`9110`.Message.Headers = [IETF.RFC.`9110`.Field(name: .retryAfter, value: .init(unchecked: value))]
            if let date { headers.append(IETF.RFC.`9110`.Field(name: .date, value: .init(unchecked: date))) }
            return Response(status: 429, headers: headers)
        }

        static func request(_ method: IETF.RFC.`9110`.Method, headers: IETF.RFC.`9110`.Message.Headers = []) -> Request {
            Request(method: method, target: IETF.RFC.`9110`.Target(unchecked: "/a"), headers: headers)
        }

        static func backoff() throws(Throttle.Error) -> Throttle.Backoff {
            try Throttle.Backoff(first: .seconds(1), ceiling: .seconds(8))
        }
    }

    extension HTTP.Client.Paced {
        @MainActor
        @Suite struct Unit {
            typealias Paced = HTTP.Client.Paced

            @Test(.timeLimit(.minutes(1))) func `a client under a rate sends at once within the limit, and the next request at the instant the limit allows`() async throws {
                let clock = Clock.Test()
                let server = Paced.Server([Paced.ok])
                let client = server.client.limited(to: [try Throttle(2, per: .seconds(1))], clock: clock)
                _ = try await client.send(Paced.request(.get))
                _ = try await client.stream(Paced.request(.get))
                #expect(server.count == 2)
                let task = Task.immediate { @MainActor in try await client.send(Paced.request(.get)) }
                await clock.advance(by: .milliseconds(499))
                #expect(server.count == 2)
                await clock.advance(by: .milliseconds(1))
                #expect(try await task.value.status == .ok)
                #expect(server.count == 3)
            }

            @Test(.timeLimit(.minutes(1))) func `an upload under a rate is admitted before it is sent`() async throws {
                let server = Paced.Server([Paced.ok])
                let client = server.client.limited(to: [try Throttle(1, per: .seconds(1))], clock: Clock.Test())
                let request = IETF.RFC.`9110`.Message.Request<HTTP.Client.Body>(
                    method: .put,
                    target: IETF.RFC.`9110`.Target(unchecked: "/a")
                )
                #expect(try await client.stream(uploading: request).status == .ok)
                #expect(server.count == 1)
            }

            @Test(.timeLimit(.minutes(1))) func `a streamed request and an upload wait for the rate as a whole request does`() async throws {
                let clock = Clock.Test()
                let server = Paced.Server([Paced.ok])
                let client = server.client.limited(to: [try Throttle(1, per: .seconds(1))], clock: clock)
                let upload = IETF.RFC.`9110`.Message.Request<HTTP.Client.Body>(method: .put, target: IETF.RFC.`9110`.Target(unchecked: "/a"))
                _ = try await client.send(Paced.request(.get))
                let streamed = Task.immediate { @MainActor in try await client.stream(Paced.request(.get)).status }
                #expect(server.count == 1)
                await clock.advance(by: .seconds(1))
                #expect(try await streamed.value == .ok)
                let uploaded = Task.immediate { @MainActor in try await client.stream(uploading: upload).status }
                #expect(server.count == 2)
                await clock.advance(by: .seconds(1))
                #expect(try await uploaded.value == .ok)
                #expect(server.count == 3)
            }

            @Test(.timeLimit(.minutes(1))) func `a request that waits for the rate and is cancelled fails as interrupted and is not sent`() async throws {
                let clock = Clock.Test()
                let server = Paced.Server([Paced.ok])
                let client = server.client.limited(to: [try Throttle(1, per: .seconds(1))], clock: clock)
                _ = try await client.send(Paced.request(.get))
                let task = Task.immediate { @MainActor in try await client.send(Paced.request(.get)) }
                task.cancel()
                await clock.advance(by: .seconds(1))
                await #expect(throws: HTTP.Client.Error.interrupted) { _ = try await task.value }
                #expect(server.count == 1)
            }

            @Test(.timeLimit(.minutes(1))) func `a refused request is sent again after the backoff, which doubles, until it is answered`() async throws {
                let clock = Clock.Test()
                let server = Paced.Server([Paced.busy, Paced.busy, Paced.ok])
                let client = server.client.retrying(limit: 3, backoff: try Paced.backoff(), clock: clock)
                let task = Task.immediate { @MainActor in try await client.send(Paced.request(.post)) }
                #expect(server.count == 1)
                await clock.advance(by: .milliseconds(999))
                #expect(server.count == 1)
                await clock.advance(by: .milliseconds(1))
                #expect(server.count == 2)
                await clock.advance(by: .milliseconds(1999))
                #expect(server.count == 2)
                await clock.advance(by: .milliseconds(1))
                #expect(try await task.value.status == .ok)
                #expect(server.count == 3)
            }

            @Test(.timeLimit(.minutes(1))) func `after the limit of retries the refusal is the response`() async throws {
                let clock = Clock.Test()
                let server = Paced.Server([Paced.busy])
                let client = server.client.retrying(limit: 2, backoff: try Paced.backoff(), clock: clock)
                let task = Task.immediate { @MainActor in try await client.send(Paced.request(.get)) }
                await clock.advance(by: .seconds(1))
                await clock.advance(by: .seconds(2))
                #expect(try await task.value.status.code == 429)
                #expect(server.count == 3)
            }

            @Test(.timeLimit(.minutes(1))) func `Retry-After in seconds is the wait, in place of the backoff`() async throws {
                let clock = Clock.Test()
                let server = Paced.Server([Paced.busy(retryAfter: "5"), Paced.ok])
                let client = server.client.retrying(limit: 3, backoff: try Paced.backoff(), clock: clock)
                let task = Task.immediate { @MainActor in try await client.send(Paced.request(.get)) }
                await clock.advance(by: .milliseconds(4999))
                #expect(server.count == 1)
                await clock.advance(by: .milliseconds(1))
                #expect(try await task.value.status == .ok)
                #expect(server.count == 2)
            }

            @Test(.timeLimit(.minutes(1))) func `Retry-After longer than the ceiling of the backoff is not waited for`() async throws {
                let server = Paced.Server([Paced.busy(retryAfter: "3600"), Paced.ok])
                let client = server.client.retrying(limit: 3, backoff: try Paced.backoff(), clock: Clock.Test())
                #expect(try await client.send(Paced.request(.get)).status.code == 429)
                #expect(server.count == 1)
            }

            @Test(.timeLimit(.minutes(1))) func `Retry-After as a date in a refusal with no Date field is read as absent`() async throws {
                let clock = Clock.Test()
                let server = Paced.Server([Paced.busy(retryAfter: "Thu, 10 Dec 2026 21:00:00 GMT"), Paced.ok])
                let client = server.client.retrying(limit: 3, backoff: try Paced.backoff(), clock: clock)
                let task = Task.immediate { @MainActor in try await client.send(Paced.request(.get)) }
                await clock.advance(by: .seconds(1))
                #expect(try await task.value.status == .ok)
            }

            @Test(.timeLimit(.minutes(1))) func `Retry-After as a date is waited for, from the Date field of the refusal`() async throws {
                let clock = Clock.Test()
                let server = Paced.Server([Paced.busy(retryAfter: "Thu, 10 Dec 2026 21:00:05 GMT", date: "Thu, 10 Dec 2026 21:00:00 GMT"), Paced.ok])
                let client = server.client.retrying(limit: 3, backoff: try Paced.backoff(), clock: clock)
                let task = Task.immediate { @MainActor in try await client.send(Paced.request(.get)) }
                await clock.advance(by: .milliseconds(4999))
                #expect(server.count == 1)
                await clock.advance(by: .milliseconds(1))
                #expect(try await task.value.status == .ok)
                #expect(server.count == 2)
            }

            @Test(.timeLimit(.minutes(1))) func `a server error is retried for an idempotent method and for a request with an idempotency key, and for no other`() async throws {
                let key = IETF.RFC.`9110`.Field(name: .init(unchecked: "Idempotency-Key"), value: .init(unchecked: "k1"))
                for (request, sent) in [(Paced.request(.get), 2), (Paced.request(.post, headers: [key]), 2), (Paced.request(.post), 1)] {
                    let clock = Clock.Test()
                    let server = Paced.Server([Paced.down, Paced.ok])
                    let client = server.client.retrying(limit: 3, backoff: try Paced.backoff(), clock: clock)
                    let task = Task.immediate { @MainActor in try await client.send(request) }
                    await clock.advance(by: .seconds(1))
                    #expect(try await task.value.status == (sent == 2 ? .ok : 503))
                    #expect(server.count == sent)
                }
            }

            @Test(.timeLimit(.minutes(1))) func `a refused stream is asked for again, and the stream that is answered is the response`() async throws {
                let clock = Clock.Test()
                let server = Paced.Server([Paced.busy, Response(status: .ok, content: [Byte(bitPattern: 7)])])
                let client = server.client.retrying(limit: 3, backoff: try Paced.backoff(), clock: clock)
                let task = Task.immediate { @MainActor in try await client.stream(Paced.request(.get)) }
                await clock.advance(by: .seconds(1))
                let response = try await task.value
                var chunks: [[Byte]] = []
                if let body = response.content {
                    for try await chunk in body { chunks.append(chunk) }
                }
                #expect(response.status == .ok)
                #expect(chunks == [[Byte(bitPattern: 7)]])
                #expect(server.count == 2)
            }

            @Test(.timeLimit(.minutes(1))) func `a request that waits to be sent again and is cancelled fails as interrupted`() async throws {
                let server = Paced.Server([Paced.busy])
                let client = server.client.retrying(limit: 3, backoff: try Paced.backoff(), clock: Clock.Test())
                let task = Task.immediate { @MainActor in try await client.send(Paced.request(.get)) }
                task.cancel()
                await #expect(throws: HTTP.Client.Error.interrupted) { _ = try await task.value }
                #expect(server.count == 1)
            }

            private static func waited(_ pause: Swift.Duration, limited: Bool) async throws -> HTTP.Client.Error? {
                let server = Paced.Server([Paced.busy]).client
                let client =
                    limited
                    ? server.limited(to: [try Throttle(1, per: pause)], clock: Ending())
                    : server.retrying(limit: 1, backoff: try Throttle.Backoff(first: pause, ceiling: pause), clock: Ending())
                do throws(HTTP.Client.Error) {
                    for _ in 0..<2 { _ = try await client.send(Paced.request(.get)) }
                    return nil
                } catch {
                    return error
                }
            }

            @Test(.timeLimit(.minutes(1))) func `a wait for a retry or a rate may end at the last instant of its clock, and no later`() async throws {
                #expect(try await Self.waited(.seconds(1), limited: false) == .interrupted)
                #expect(try await Self.waited(.seconds(1), limited: true) == .interrupted)
                await #expect(processExitsWith: .failure) { _ = try await Self.waited(.seconds(1) + Swift.Duration(attoseconds: 1), limited: false) }
                await #expect(processExitsWith: .failure) { _ = try await Self.waited(.seconds(1) + Swift.Duration(attoseconds: 1), limited: true) }
            }

            @Test(.timeLimit(.minutes(1))) func `an error of the client is not retried`() async throws {
                let calls = Atomic<Int>(0)
                let client = HTTP.Client { _ throws(HTTP.Client.Error) in
                    calls.add(1, ordering: .sequentiallyConsistent)
                    throw .unreachable
                }
                .retrying(limit: 3, backoff: try Paced.backoff(), clock: Clock.Test())
                await #expect(throws: HTTP.Client.Error.unreachable) { _ = try await client.send(Paced.request(.get)) }
                #expect(calls.load(ordering: .sequentiallyConsistent) == 1)
            }
        }
    }
#endif
