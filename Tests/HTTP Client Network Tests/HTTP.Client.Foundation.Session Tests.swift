#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux))
    import Byte
    import Cardinal
    import Foundation
    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif
    import HTTP
    import HTTP_Client
    import HTTP_Client_Foundation_Integration
    import IETF_RFC_9110
    import Socket
    import Socket_Event
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing

    extension HTTP.Client.Network {
        @Suite(.hang) struct Session {
            typealias Local = HTTP.Client.Network.Integration.Local

            final class Causes: Sendable {
                // SAFETY: a lock, because the report closure cannot await; each access appends or reads.
                let seen = Mutex<[any Swift.Error]>([])

                var report: @Sendable (any Swift.Error) -> Void { { cause in self.seen.withLock { $0.append(cause) } } }

                var all: [any Swift.Error] { seen.withLock { $0 } }

                var code: URLError.Code? { (all.first as? URLError)?.code }
            }

            final class Refuser: NSObject, URLSessionTaskDelegate, Sendable {
                // SAFETY: a lock, because delegate callbacks cannot await; each access counts or reads.
                let asked = Mutex(0)

                func urlSession(
                    _ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void
                ) {
                    asked.withLock { $0 += 1 }
                    completionHandler(nil)
                }
            }

            final class Decider: NSObject, URLSessionTaskDelegate, Sendable {
                // SAFETY: a lock, because delegate callbacks cannot await; each access counts or reads.
                let challenged = Mutex(0)

                func urlSession(
                    _ session: URLSession,
                    task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
                ) {
                    challenged.withLock { $0 += 1 }
                    completionHandler(.performDefaultHandling, nil)
                }
            }

            static func respond(to request: Swift.String) -> [UInt8]? {
                let path = request.split(separator: " " as Character).dropFirst().first.map { Swift.String($0) } ?? ""
                let sent = request.range(of: "\r\n\r\n").map { Swift.String(request[$0.upperBound...]) } ?? ""
                let body = request.lowercased().contains("transfer-encoding: chunked") ? unchunked(sent) : sent
                let asked = request.lowercased().contains("x-asked: yes")
                switch path {
                case "/echo":
                    return Array(
                        ("HTTP/1.1 200 OK\r\nConnection: close\r\nX-Asked: \(asked)\r\n"
                            + "Content-Length: \(body.utf8.count)\r\n\r\n\(body)").utf8
                    )

                case "/redirect":
                    return Array(
                        "HTTP/1.1 307 Temporary Redirect\r\nConnection: close\r\nLocation: /echo\r\nContent-Length: 0\r\n\r\n".utf8
                    )

                case "/loop":
                    return Array(
                        "HTTP/1.1 307 Temporary Redirect\r\nConnection: close\r\nLocation: /loop\r\nContent-Length: 0\r\n\r\n".utf8
                    )

                case "/challenge":
                    return Array(
                        ("HTTP/1.1 401 Unauthorized\r\nConnection: close\r\nWWW-Authenticate: Basic realm=\"here\"\r\n"
                            + "Content-Length: 0\r\n\r\n").utf8
                    )

                case "/chunked":
                    return Array(
                        "HTTP/1.1 200 OK\r\nConnection: close\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n".utf8
                    )

                default:
                    return nil
                }
            }

            static func unchunked(_ framed: Swift.String) -> Swift.String {
                var rest = ArraySlice(framed.utf8)
                var content: [UInt8] = []
                while let end = rest.firstIndex(of: UInt8(ascii: "\r")),
                    let size = Int(Swift.String(decoding: rest[..<end], as: UTF8.self), radix: 16), size > 0
                {
                    let chunk = rest[end...].dropFirst(2)
                    content += chunk.prefix(size)
                    rest = chunk.dropFirst(size + 2)
                }
                return Swift.String(decoding: content, as: UTF8.self)
            }

            static func whole(_ received: Swift.String) -> Bool {
                guard let end = received.range(of: "\r\n\r\n") else { return false }
                let head = received[..<end.lowerBound].lowercased()
                let body = received[end.upperBound...]
                if head.contains("transfer-encoding: chunked") { return body.hasSuffix("0\r\n\r\n") }
                guard let field = head.range(of: "content-length: ") else { return true }
                let length = Int(head[field.upperBound...].prefix { $0.isNumber }) ?? 0
                return body.utf8.count >= length
            }

            static func serve(
                arrived: AsyncStream<Void>.Continuation? = nil,
                _ body: (Int) async throws -> Void
            ) async throws {
                let listener = try await Socket.Listener(on: .ipv4(.loopback(port: 0)), io: .events(on: .shared()))
                let port = try Local.port(of: listener)
                let server = Task {
                    while !Task.isCancelled {
                        do throws(Socket.Failure) {
                            let accepted = try await listener.accept()
                            var connection = accepted.connection
                            var received = ""
                            while !Self.whole(received) {
                                let octets = await connection.reader.octets()
                                guard !octets.isEmpty else { break }
                                received += Swift.String(decoding: octets, as: UTF8.self)
                            }
                            arrived?.yield()
                            if let answer = Self.respond(to: received) {
                                await connection.writer.send(answer)
                            } else {
                                while !(await connection.reader.octets()).isEmpty {}
                            }
                            await connection.close()
                        } catch {
                            return
                        }
                    }
                }
                do throws(any Swift.Error) {
                    try await body(port)
                } catch {
                    server.cancel()
                    await server.value
                    throw error
                }
                server.cancel()
                await server.value
            }

            static func request(
                _ path: Swift.String,
                port: Int,
                method: IETF.RFC.`9110`.Method = .get,
                content: Swift.String? = nil
            ) -> IETF.RFC.`9110`.Message.Request<[Byte]> {
                var request = Local.get(port: port, path: path)
                request.method = method
                request.content = content.map { HTTP.Client.Network.Upload.bytes($0) }
                return request
            }

            static func upload(
                _ path: Swift.String,
                port: Int,
                _ body: HTTP.Client.Body
            ) -> IETF.RFC.`9110`.Message.Request<HTTP.Client.Body> {
                IETF.RFC.`9110`.Message.Request(
                    method: .post,
                    target: IETF.RFC.`9110`.Target(unchecked: "http://127.0.0.1:\(port)\(path)"),
                    content: body
                )
            }

            static func single(_ text: Swift.String) -> HTTP.Client.Body {
                HTTP.Client.Body {
                    var rest = ArraySlice([HTTP.Client.Network.Upload.bytes(text)])
                    return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in rest.popFirst() }
                }
            }

            static func session(delegate: (any URLSessionDelegate)? = nil, timeout: TimeInterval? = nil) -> URLSession {
                let configuration = URLSessionConfiguration.ephemeral
                if let timeout { configuration.timeoutIntervalForRequest = timeout }
                return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            }

            @Test func `a whole request has its whole answer, and the URLRequest can be adjusted`() async throws {
                try await Self.serve { port in
                    let client = HTTP.Client.foundation(
                        session: Self.session(),
                        adjusting: { $0.setValue("yes", forHTTPHeaderField: "X-Asked") }
                    )
                    let response = try await client.send(Self.request("/echo", port: port, method: .post, content: "hello"))
                    #expect(response.status.code == 200)
                    #expect(response.content.map(Local.text) == "hello")
                    #expect(response.headers.contains { "\($0.name)".lowercased() == "x-asked" && "\($0.value)" == "true" })
                }
            }

            @Test func `the answer's body says its length where the session knows it`() async throws {
                try await Self.serve { port in
                    let client = HTTP.Client.foundation(session: Self.session())
                    let known = try await client.stream(Self.request("/echo", port: port, method: .post, content: "hello"))
                    #expect(known.content?.length == Cardinal(UInt(5)))
                    #expect(await Local.read(known.content).bytes.count == 5)
                    let unknown = try await client.stream(Self.request("/chunked", port: port))
                    #expect(unknown.content?.length == nil)
                    #expect(await Local.read(unknown.content).bytes.count == 5)
                }
            }

            @Test func `the client follows no redirect unless the session is to, and then the body is sent again`() async throws {
                try await Self.serve { port in
                    let refuser = Refuser()
                    let client = HTTP.Client.foundation(session: Self.session(delegate: refuser))
                    let asked = Self.request("/redirect", port: port, method: .post, content: "hello")
                    #expect(try await client.send(asked).status.code == 307)
                    #expect(try await client.send(Self.request("/redirect", port: port)).status.code == 307)
                    #expect(refuser.asked.withLock { $0 } == 0)

                    let decided = HTTP.Client.foundation(session: Self.session(delegate: refuser), redirects: .session)
                    #expect(try await decided.send(asked).status.code == 307)
                    #expect(refuser.asked.withLock { $0 } == 1)

                    let followed = HTTP.Client.foundation(session: Self.session(), redirects: .session)
                    let answer = try await followed.send(asked)
                    #expect(answer.status.code == 200)
                    #expect(answer.content.map(Local.text) == "hello")

                    let again = HTTP.Client.Body(chunks: [HTTP.Client.Network.Upload.bytes("again")])
                    let uploaded = try await followed.stream(uploading: Self.upload("/redirect", port: port, again))
                    #expect(uploaded.status.code == 200)
                    #expect(await Local.read(uploaded.content).bytes == HTTP.Client.Network.Upload.bytes("again"))
                }
            }

            @Test func `redirects that go round are left off, and the cause is told`() async throws {
                try await Self.serve { port in
                    let causes = Causes()
                    let client = HTTP.Client.foundation(session: Self.session(), redirects: .session, failing: causes.report)
                    await #expect(throws: HTTP.Client.Error.unreachable) {
                        _ = try await client.send(Self.request("/loop", port: port, method: .post, content: "hello"))
                    }
                    #expect(causes.code == .httpTooManyRedirects)
                }
            }

            @Test func `a body that is read once ends a redirected exchange with a stated failure where it is streamed`() async throws {
                try await Self.serve { port in
                    let causes = Causes()
                    let client = HTTP.Client.foundation(session: Self.session(), redirects: .session, failing: causes.report)
                    let asked = Self.upload("/redirect", port: port, Self.single("once"))
                    #if canImport(Darwin)
                        await #expect(throws: HTTP.Client.Error.interrupted) { _ = try await client.stream(uploading: asked) }
                        #expect(causes.all.first as? HTTP.Client.Body.Error == .consumed)
                    #else
                        let answer = try await client.stream(uploading: asked)
                        #expect(await Local.read(answer.content).bytes == HTTP.Client.Network.Upload.bytes("once"))
                        #expect(causes.all.isEmpty)
                    #endif
                }
            }

            @Test func `an upload whose body ends at once is answered each time, however many are sent`() async throws {
                try await Self.serve { port in
                    let client = HTTP.Client.foundation(session: Self.session())
                    let bodies: [HTTP.Client.Body] = [Self.single(""), HTTP.Client.Body(chunks: [])]
                    for body in repeatElement(bodies, count: 1000).joined() {
                        let answer = try await client.stream(uploading: Self.upload("/echo", port: port, body))
                        #expect(answer.status.code == 200)
                        #expect(await Local.read(answer.content).bytes.isEmpty)
                    }
                }
            }

            @Test func `a challenge is the session's delegate's to decide, else the session's own`() async throws {
                try await Self.serve { port in
                    let asked = Self.request("/challenge", port: port)
                    let decider = Decider()
                    for delegate in [decider, nil] {
                        let client = HTTP.Client.foundation(session: Self.session(delegate: delegate))
                        let status = try await client.send(asked).status.code
                        #expect(status == 401)
                    }
                    #expect(decider.challenged.withLock { $0 } > 0)
                }
            }

            @Test func `a client told of no one to report to still fails a refused connection as unreachable`() async throws {
                let port = try await Local.unused()
                let asked = Self.request("/echo", port: port)
                await #expect(throws: HTTP.Client.Error.unreachable) {
                    _ = try await HTTP.Client.foundation(session: Self.session()).send(asked)
                }
                await #expect(throws: HTTP.Client.Error.unreachable) {
                    _ = try await HTTP.Client(streaming: .foundation(session: Self.session())).stream(asked)
                }
            }

            @Test func `a refused connection gives its URLError`() async throws {
                let port = try await Local.unused()
                let causes = Causes()
                let client = HTTP.Client.foundation(session: Self.session(), failing: causes.report)
                await #expect(throws: HTTP.Client.Error.unreachable) {
                    _ = try await client.send(Self.request("/echo", port: port))
                }
                #expect(causes.all.count == 1)
                #expect(causes.code == .cannotConnectToHost)
            }

            @Test func `a body's producer that fails gives its error`() async throws {
                try await Self.serve { port in
                    let causes = Causes()
                    let client = HTTP.Client.foundation(session: Self.session(), failing: causes.report)
                    let body = HTTP.Client.Body {
                        HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in throw .malformed }
                    }
                    await #expect(throws: HTTP.Client.Error.malformed) {
                        _ = try await client.stream(uploading: Self.upload("/echo", port: port, body))
                    }
                    #expect(causes.all.first as? HTTP.Client.Error == .malformed)
                }
            }

            @Test func `a cancelled exchange gives a cancellation`() async throws {
                let (arrived, arrive) = AsyncStream<Void>.makeStream()
                try await Self.serve(arrived: arrive) { port in
                    let causes = Causes()
                    let client = HTTP.Client.foundation(session: Self.session(), failing: causes.report)
                    let asked = Self.request("/hang", port: port)
                    let sending = Task { () async -> Bool in
                        do throws(HTTP.Client.Error) {
                            _ = try await client.send(asked)
                            return false
                        } catch {
                            return true
                        }
                    }
                    for await _ in arrived { break }
                    sending.cancel()
                    #expect(await sending.value)
                    #expect(causes.all.first is CancellationError)
                }
            }

            @Test func `with no timeout given the session's holds, and a given one overrides it`() async throws {
                try await Self.serve { port in
                    let theirs = Causes()
                    let kept = HTTP.Client.foundation(session: Self.session(timeout: 1), failing: theirs.report)
                    await #expect(throws: HTTP.Client.Error.unreachable) { _ = try await kept.send(Self.request("/hang", port: port)) }
                    #expect(theirs.code == .timedOut)

                    let ours = Causes()
                    let given = HTTP.Client.foundation(session: Self.session(timeout: 600), timeout: .seconds(1), failing: ours.report)
                    await #expect(throws: HTTP.Client.Error.unreachable) { _ = try await given.send(Self.request("/hang", port: port)) }
                    #expect(ours.code == .timedOut)
                }
            }
        }
    }
#endif
