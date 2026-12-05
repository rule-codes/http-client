#if AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import Cardinal
    import HTTP
    import HTTP_Client
    import HTTP_Client_Network
    import NIOCore
    import NIOHTTP1
    import NIOPosix
    import IETF_RFC_9110
    import Testing

    extension HTTP.Client {
        @Suite struct Network {}
    }

    extension HTTP.Client.Network {
        @Suite struct Integration {
            @Test func `a redirect is not followed: the 3xx answer comes back as it is`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.network(limit: 1024, timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/redirect"))
                    #expect(response.status.code == 302)
                    #expect(
                        response.headers.contains { "\($0.name)".lowercased() == "location" && "\($0.value)" == "/target" }
                    )
                    #expect(response.content.map(Local.text) == "moved")
                }
            }

            @Test func `a body longer than the limit is cut to limit + 1 bytes`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.network(limit: 100, timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/large"))
                    #expect(response.status.code == 200)
                    #expect(response.content?.count == 101)
                    #expect(response.content.map(Local.text) == String(repeating: "a", count: 101))
                }
            }

            @Test func `a body of exactly the limit comes back whole`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.network(limit: Cardinal(UInt(Local.large)), timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/large"))
                    #expect(response.status.code == 200)
                    #expect(response.content?.count == Local.large)
                }
            }

            @Test func `a streamed answer: status and headers, then the chunks in order and whole`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/stream"))
                    #expect(response.status.code == 200)
                    #expect(
                        response.headers.contains {
                            "\($0.name)".lowercased() == "content-type" && "\($0.value)" == "text/event-stream"
                        }
                    )
                    let (bytes, failure) = await Local.read(response.content)
                    #expect(Local.text(bytes) == "data: one\n\ndata: two\n\ndata: three\n\n")
                    #expect(failure == nil)
                }
            }

            @Test func `a long streamed body arrives whole, in more than one chunk`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/counted"))
                    var chunks = 0
                    let (bytes, failure) = await Local.read(response.content) { chunks += 1 }
                    #expect(failure == nil)
                    #expect(chunks > 1)
                    // Byte `i` of the body is `i mod 251`, so a lost, repeated or moved chunk shows.
                    #expect(bytes.count == Local.large)
                    #expect(bytes.enumerated().allSatisfy { $0.element.bitPattern == UInt8($0.offset % 251) })
                }
            }

            @Test(.timeLimit(.minutes(1)))
            func `the answer comes before the body ends, and cancelling the reading task closes the connection`()
                async throws
            {
                let (arrived, first) = AsyncStream<Void>.makeStream()
                let (closed, close) = AsyncStream<Void>.makeStream()
                try await Local.serve(
                    { port in
                        // `/endless` sends one chunk and never ends its body, so `send` returning shows
                        // that the status and headers come first.
                        let reader = Task { () async -> (bytes: [Byte], failure: HTTP.Client.Error?) in
                            do throws(HTTP.Client.Error) {
                                let response = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                                    .send(Local.get(port: port, path: "/endless"))
                                return await Local.read(response.content) { first.yield() }
                            } catch {
                                return ([], error)
                            }
                        }
                        for await _ in arrived { break }
                        reader.cancel()
                        let (bytes, failure) = await reader.value
                        #expect(Local.text(bytes) == "first")
                        #expect(failure == .interrupted)
                        for await _ in closed { break }
                    },
                    closed: { close.yield() }
                )
            }

            @Test func `a connection that closes in the middle of the body fails the reader with interrupted`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/broken"))
                    #expect(response.status.code == 200)
                    let (bytes, failure) = await Local.read(response.content)
                    #expect("0123456789".hasPrefix(Local.text(bytes)))
                    #expect(failure == .interrupted)
                }
            }

            @Test func `a streaming request to a port nobody listens on is unreachable`() async throws {
                let port = try await Local.unused()
                await #expect(throws: HTTP.Client.Error.unreachable) {
                    _ = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/stream"))
                }
            }

            /// A server on a local port that answers `/redirect` with a 302 to `/target`,
            /// and `/large` with `Local.large` bytes of `a`, sent in many chunks.
            ///
            /// For streaming: `/stream` answers three events without a length, each flushed on its own;
            /// `/counted` answers `Local.large` bytes, byte `i` being `i mod 251`; `/endless` answers one
            /// chunk and never ends its body; `/broken` promises 100 bytes, sends 10 and closes.
            enum Local {
                static let large = 64 * 1024

                static func text(_ bytes: [Byte]) -> String {
                    String(decoding: bytes.map(\.bitPattern), as: UTF8.self)
                }

                static func get(port: Int, path: String) -> IETF.RFC.`9110`.Message.Request<[Byte]> {
                    IETF.RFC.`9110`.Message.Request(
                        method: .get,
                        target: IETF.RFC.`9110`.Target(unchecked: "http://127.0.0.1:\(port)\(path)")
                    )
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

                /// A port that was free a moment ago: bound and closed again.
                static func unused() async throws -> Int {
                    let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                        .bind(host: "127.0.0.1", port: 0)
                        .get()
                    let port = try #require(channel.localAddress?.port)
                    try await channel.close()
                    return port
                }

                /// `closed` runs each time a connection to the server goes away.
                static func serve(
                    _ body: (Int) async throws -> Void,
                    closed: @escaping @Sendable () -> Void = {}
                ) async throws {
                    let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                        .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
                        .childChannelInitializer { channel in
                            channel.pipeline.configureHTTPServerPipeline().flatMap {
                                channel.pipeline.addHandler(Handler(closed: closed))
                            }
                        }
                        .bind(host: "127.0.0.1", port: 0)
                        .get()
                    // swift-linter:disable:next do throws for typed catch
                    // REASON: `body` and `#require` throw untyped errors.
                    do {
                        try await body(try #require(channel.localAddress?.port))
                    } catch {
                        try await channel.close()
                        throw error
                    }
                    try await channel.close()
                }

                final class Handler: ChannelInboundHandler, Sendable {
                    typealias InboundIn = HTTPServerRequestPart
                    typealias OutboundOut = HTTPServerResponsePart

                    let closed: @Sendable () -> Void

                    init(closed: @escaping @Sendable () -> Void) {
                        self.closed = closed
                    }

                    func channelInactive(context: ChannelHandlerContext) {
                        closed()
                        context.fireChannelInactive()
                    }

                    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                        guard case .head(let head) = unwrapInboundIn(data) else { return }
                        switch head.uri {
                        case "/redirect":
                            respond(context, status: .found, headers: [("Location", "/target")], chunks: [Array("moved".utf8)])

                        case "/large":
                            respond(
                                context,
                                status: .ok,
                                headers: [],
                                chunks: Array(
                                    repeating: Array(repeating: UInt8(ascii: "a"), count: 1024),
                                    count: Local.large / 1024
                                )
                            )

                        case "/stream":
                            begin(context, [("Content-Type", "text/event-stream")])
                            for event in ["data: one\n\n", "data: two\n\n", "data: three\n\n"] {
                                context.writeAndFlush(part(Array(event.utf8)), promise: nil)
                            }
                            context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)

                        case "/counted":
                            begin(context, [])
                            for start in stride(from: 0, to: Local.large, by: 1000) {
                                let chunk = (start..<min(start + 1000, Local.large)).map { UInt8($0 % 251) }
                                context.writeAndFlush(part(chunk), promise: nil)
                            }
                            context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)

                        case "/endless":
                            begin(context, [])
                            context.writeAndFlush(part(Array("first".utf8)), promise: nil)

                        case "/broken":
                            begin(context, [("Content-Length", "100")])
                            context.writeAndFlush(part(Array("0123456789".utf8)), promise: nil)
                            context.close(promise: nil)

                        default:
                            respond(context, status: .notFound, headers: [], chunks: [])
                        }
                    }

                    private func begin(_ context: ChannelHandlerContext, _ headers: [(String, String)]) {
                        context.writeAndFlush(
                            wrapOutboundOut(
                                .head(HTTPResponseHead(version: .http1_1, status: .ok, headers: HTTPHeaders(headers)))
                            ),
                            promise: nil
                        )
                    }

                    private func part(_ bytes: [UInt8]) -> NIOAny {
                        wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: bytes))))
                    }

                    private func respond(
                        _ context: ChannelHandlerContext,
                        status: HTTPResponseStatus,
                        headers: [(String, String)],
                        chunks: [[UInt8]]
                    ) {
                        var fields = HTTPHeaders(headers)
                        fields.add(name: "Content-Length", value: "\(chunks.reduce(0) { $0 + $1.count })")
                        context.write(
                            wrapOutboundOut(.head(HTTPResponseHead(version: .http1_1, status: status, headers: fields))),
                            promise: nil
                        )
                        for chunk in chunks {
                            context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: chunk)))), promise: nil)
                        }
                        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
                    }
                }
            }
        }
    }
#endif
