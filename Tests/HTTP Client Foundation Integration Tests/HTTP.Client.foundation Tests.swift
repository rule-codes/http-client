#if canImport(Darwin)
    import Byte
    import Foundation
    import HTTP
    import HTTP_Client
    import HTTP_Client_Foundation_Integration
    import IETF_RFC_9110
    import Testing

    extension HTTP.Client {
        @Suite struct Session {}
    }

    extension HTTP.Client.Session {
        @Suite struct Integration {
            static let base = URL(string: "http://stub.test")

            static func bytes(_ text: String) -> [Byte] { Array(text.utf8).map { Byte(bitPattern: $0) } }

            static func text(_ bytes: [Byte]) -> String {
                String(decoding: bytes.map(\.bitPattern), as: UTF8.self)
            }

            static func field(_ name: String, in headers: IETF.RFC.`9110`.Message.Headers) -> String? {
                headers.first { "\($0.name)".lowercased() == name.lowercased() }.map { "\($0.value)" }
            }

            static func get(_ path: String) -> IETF.RFC.`9110`.Message.Request<[Byte]> {
                IETF.RFC.`9110`.Message.Request(method: .get, target: IETF.RFC.`9110`.Target(unchecked: path))
            }

            /// Reads `body` to its end or its failure, and tells `each` about every chunk.
            static func read(
                _ body: HTTP.Client.Body?,
                each: () -> Void = {}
            ) async -> (bytes: [Byte], failure: HTTP.Client.Error?) {
                var bytes: [Byte] = []
                guard let body else { return (bytes, nil) }
                do throws(HTTP.Client.Error) {
                    for try await chunk in body {
                        bytes.append(contentsOf: chunk)
                        each()
                    }
                    return (bytes, nil)
                } catch {
                    return (bytes, error)
                }
            }

            @Test func `a request becomes a URLRequest: its target resolved, method, fields and body, Host left out`() throws {
                let request = IETF.RFC.`9110`.Message.Request<[Byte]>(
                    method: .post,
                    target: IETF.RFC.`9110`.Target(unchecked: "/asked?q=1"),
                    headers: [
                        IETF.RFC.`9110`.Field(name: .host, value: .init(unchecked: "rule.law")),
                        IETF.RFC.`9110`.Field(name: .init(unchecked: "X-Asked"), value: .init(unchecked: "yes")),
                    ],
                    content: Self.bytes("hello")
                )
                let sent = try URLRequest(request, relativeTo: Self.base)
                #expect(sent.url?.absoluteString == "http://stub.test/asked?q=1")
                #expect(sent.httpMethod == "POST")
                #expect(sent.value(forHTTPHeaderField: "X-Asked") == "yes")
                #expect(sent.value(forHTTPHeaderField: "Host") == nil)
                #expect(sent.httpBody == Data("hello".utf8))
            }

            @Test func `a relative target with no base is malformed`() {
                #expect(throws: HTTP.Client.Error.malformed) {
                    _ = try URLRequest(Self.get("/asked"), relativeTo: nil)
                }
            }

            @Test func `an HTTP response becomes a response with its status, fields and the content given`() throws {
                let url = try #require(Self.base)
                let answered = try #require(
                    HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["X-Answer": "gone"])
                )
                let response = try IETF.RFC.`9110`.Message.Response(answered, content: Self.bytes("body"))
                #expect(response.status.code == 404)
                #expect(Self.field("X-Answer", in: response.headers) == "gone")
                #expect(response.content == Self.bytes("body"))
            }

            @Test func `a response that is not HTTP is malformed`() throws {
                let url = try #require(Self.base)
                let answered = URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
                #expect(throws: HTTP.Client.Error.malformed) {
                    _ = try IETF.RFC.`9110`.Message.Response(answered, content: Self.bytes(""))
                }
            }

            @Test func `the client sends the request and gives the whole answer, a 404 included`() async throws {
                let client = HTTP.Client.foundation(relativeTo: Self.base, session: Stub.session, timeout: .seconds(10))
                var request = Self.get("/echo")
                request.method = .post
                request.headers.append(IETF.RFC.`9110`.Field(name: .init(unchecked: "X-Asked"), value: .init(unchecked: "yes")))
                request.content = Self.bytes("hello")
                let response = try await client.send(request)
                #expect(response.status.code == 200)
                #expect(Self.field("X-Method", in: response.headers) == "POST")
                #expect(Self.field("X-Asked", in: response.headers) == "yes")
                #expect(response.content.map(Self.text) == "hello")

                let missing = try await client.send(Self.get("/missing"))
                #expect(missing.status.code == 404)
                #expect(missing.content.map(Self.text) == "gone")
            }

            @Test func `a streamed answer: status and headers, then the body whole and in order`() async throws {
                let response = try await HTTP.Client.Streaming.foundation(relativeTo: Self.base, session: Stub.session, timeout: .seconds(10))
                    .send(Self.get("/stream"))
                #expect(response.status.code == 200)
                #expect(Self.field("Content-Type", in: response.headers) == "text/event-stream")
                let (bytes, failure) = await Self.read(response.content)
                #expect(Self.text(bytes) == "data: one\n\ndata: two\n\ndata: three\n\n")
                #expect(failure == nil)
            }

            @Test func `a body that breaks after it began fails the reader with interrupted`() async throws {
                let response = try await HTTP.Client.Streaming.foundation(relativeTo: Self.base, session: Stub.session, timeout: .seconds(10))
                    .send(Self.get("/broken"))
                let (bytes, failure) = await Self.read(response.content)
                #expect("0123456789".hasPrefix(Self.text(bytes)))
                #expect(failure == .interrupted)
            }

            @Test func `a request that fails before the answer is unreachable`() async {
                await #expect(throws: HTTP.Client.Error.unreachable) {
                    _ = try await HTTP.Client.Streaming.foundation(relativeTo: Self.base, session: Stub.session, timeout: .seconds(10))
                        .send(Self.get("/unreachable"))
                }
                await #expect(throws: HTTP.Client.Error.unreachable) {
                    _ = try await HTTP.Client.foundation(relativeTo: Self.base, session: Stub.session, timeout: .seconds(10))
                        .send(Self.get("/unreachable"))
                }
            }

            @Test(.timeLimit(.minutes(1)))
            func `the answer comes before the body ends, and cancelling the reading task stops the request`() async {
                // `/endless` sends one chunk and never ends its body, so `send` returning shows that
                // the status and headers come first.
                let (arrived, first) = AsyncStream<Void>.makeStream()
                let reader = Task { () async -> (bytes: [Byte], failure: HTTP.Client.Error?) in
                    do throws(HTTP.Client.Error) {
                        let response = try await HTTP.Client.Streaming.foundation(
                            relativeTo: Self.base,
                            session: Stub.session,
                            timeout: .seconds(10)
                        )
                        .send(Self.get("/endless"))
                        return await Self.read(response.content) { first.yield() }
                    } catch {
                        return ([], error)
                    }
                }
                for await _ in arrived { break }
                reader.cancel()
                let (bytes, failure) = await reader.value
                #expect(Self.text(bytes) == "first")
                #expect(failure == .interrupted)
                for await _ in Stub.stopped { break }
            }

            /// An in-process URL loader for the session `Stub.session`.
            ///
            /// `/echo` answers 200 with the request's method as `X-Method`, its `X-Asked` field and its
            /// body; `/missing` answers 404 with `gone`; `/stream` answers three events, each loaded on
            /// its own; `/broken` loads 10 bytes and then fails; `/endless` loads one chunk and never ends,
            /// and tells `stopped` when it is stopped; `/unreachable` fails before any answer.
            final class Stub: URLProtocol, @unchecked Sendable {
                static let session: URLSession = {
                    let configuration = URLSessionConfiguration.ephemeral
                    configuration.protocolClasses = [Stub.self]
                    return URLSession(configuration: configuration)
                }()

                static let stopping = AsyncStream<Void>.makeStream()
                static var stopped: AsyncStream<Void> { stopping.stream }

                override static func canInit(with request: URLRequest) -> Bool { true }

                override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

                override func startLoading() {
                    guard let client, let url = request.url else { return }
                    switch url.path {
                    case "/echo":
                        answer(
                            client,
                            url,
                            status: 200,
                            fields: [
                                "X-Method": request.httpMethod ?? "",
                                "X-Asked": request.value(forHTTPHeaderField: "X-Asked") ?? "",
                            ],
                            chunks: [body()]
                        )
                        client.urlProtocolDidFinishLoading(self)

                    case "/missing":
                        answer(client, url, status: 404, fields: [:], chunks: [Data("gone".utf8)])
                        client.urlProtocolDidFinishLoading(self)

                    case "/stream":
                        answer(
                            client,
                            url,
                            status: 200,
                            fields: ["Content-Type": "text/event-stream"],
                            chunks: ["data: one\n\n", "data: two\n\n", "data: three\n\n"].map { Data($0.utf8) }
                        )
                        client.urlProtocolDidFinishLoading(self)

                    case "/broken":
                        answer(client, url, status: 200, fields: [:], chunks: [Data("0123456789".utf8)])
                        client.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))

                    case "/endless":
                        answer(client, url, status: 200, fields: [:], chunks: [Data("first".utf8)])

                    default:
                        client.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
                    }
                }

                override func stopLoading() {
                    if request.url?.path == "/endless" { Self.stopping.continuation.yield() }
                }

                private func answer(
                    _ client: any URLProtocolClient,
                    _ url: URL,
                    status: Int,
                    fields: [String: String],
                    chunks: [Data]
                ) {
                    // URLSession holds back an answer with no Content-Type until it can guess one.
                    var fields = fields
                    if fields["Content-Type"] == nil { fields["Content-Type"] = "application/octet-stream" }
                    guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)
                    else { return }
                    client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    for chunk in chunks {
                        client.urlProtocol(self, didLoad: chunk)
                    }
                }

                /// The request's body, which URLSession hands to a loader as a stream.
                private func body() -> Data {
                    if let body = request.httpBody { return body }
                    guard let stream = request.httpBodyStream else { return Data() }
                    stream.open()
                    defer { stream.close() }
                    var body = Data()
                    var buffer = [UInt8](repeating: 0, count: 1024)
                    while stream.hasBytesAvailable {
                        let count = unsafe stream.read(&buffer, maxLength: buffer.count)
                        guard count > 0 else { break }
                        body.append(contentsOf: buffer[..<count])
                    }
                    return body
                }
            }
        }
    }
#endif
