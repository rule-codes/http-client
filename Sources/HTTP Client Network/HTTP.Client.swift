#if AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import AsyncHTTPClient
    import Byte
    public import Cardinal
    public import HTTP
    public import HTTP_Client
    public import IP_Address
    import NIOCore
    import NIOHTTP1
    import IETF_RFC_9110

    extension HTTP.Client {
        public static func network(limit: Cardinal, timeout: Duration) -> Self {
            network(limit: limit, timeout: timeout, clock: ContinuousClock())
        }

        public static func network(
            limit: Cardinal,
            timeout: Duration,
            clock: some Clock<Duration>
        ) -> Self {
            Self(
                send: { request throws(HTTP.Client.Error) in
                    try await Network.whole(request, over: Network.streaming, limit: limit, timeout: timeout, clock: clock)
                },
                streaming: .network(timeout: timeout, clock: clock)
            )
        }

        public static func network(at address: IP.Address, limit: Cardinal, timeout: Duration) -> Self {
            network(at: address, limit: limit, timeout: timeout, clock: ContinuousClock())
        }

        public static func network(
            at address: IP.Address,
            limit: Cardinal,
            timeout: Duration,
            clock: some Clock<Duration>
        ) -> Self {
            Self { request throws(HTTP.Client.Error) in
                let pinned = HTTPClient(
                    eventLoopGroup: HTTPClient.defaultEventLoopGroup,
                    configuration: Network.configuration(pinning: request.target, to: address)
                )
                let outcome: Result<IETF.RFC.`9110`.Message.Response<[Byte]>, HTTP.Client.Error>
                do throws(HTTP.Client.Error) {
                    outcome = .success(
                        try await Network.whole(request, over: pinned, limit: limit, timeout: timeout, clock: clock)
                    )
                } catch {
                    outcome = .failure(error)
                }
                do {
                    try await pinned.shutdown().get()
                } catch {}
                return try outcome.get()
            }
        }
    }

    extension HTTP.Client.Network {
        static func whole(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            over client: HTTPClient,
            limit: Cardinal,
            timeout: Duration,
            clock: some Clock<Duration>
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            let limit = Int(clamping: limit)
            let outgoing = try outgoing(request)
            let deadline = NIODeadline.now() + .nanoseconds(nanoseconds(timeout))
            do {
                return try await withThrowingTaskGroup(of: IETF.RFC.`9110`.Message.Response<[Byte]>?.self) { group in
                    group.addTask {
                        let response = try await client.execute(outgoing, deadline: deadline)
                        var body: [Byte] = []
                        for try await chunk in response.body {
                            body.append(
                                contentsOf: chunk.readableBytesView.prefix(limit + 1 - body.count).map(
                                    Byte.init(bitPattern:)
                                )
                            )
                            if body.count > limit { break }
                        }
                        return IETF.RFC.`9110`.Message.Response(
                            status: .init(Int(response.status.code)),
                            headers: headers(response.headers),
                            content: body
                        )
                    }
                    group.addTask {
                        try await clock.sleep(for: timeout)
                        return nil
                    }
                    defer { group.cancelAll() }
                    guard case let response?? = try await group.next() else { throw HTTP.Client.Error.unreachable }
                    return response
                }
            } catch {
                throw .unreachable
            }
        }
    }
#elseif Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    public import Cardinal
    public import HTTP
    public import HTTP_Client
    public import IP_Address
    import IETF_RFC_9110

    extension HTTP.Client {
        public static func network(limit: Cardinal, timeout: Duration) -> Self {
            network(limit: limit, timeout: timeout, clock: ContinuousClock())
        }

        public static func network(
            limit: Cardinal,
            timeout: Duration,
            clock: some Clock<Duration>
        ) -> Self {
            Self(
                send: { request throws(HTTP.Client.Error) in
                    try await Network.whole(request, at: nil, limit: limit, timeout: timeout, clock: clock)
                },
                streaming: .network(timeout: timeout, clock: clock)
            )
        }

        public static func network(at address: IP.Address, limit: Cardinal, timeout: Duration) -> Self {
            network(at: address, limit: limit, timeout: timeout, clock: ContinuousClock())
        }

        public static func network(
            at address: IP.Address,
            limit: Cardinal,
            timeout: Duration,
            clock: some Clock<Duration>
        ) -> Self {
            Self { request throws(HTTP.Client.Error) in
                try await Network.whole(request, at: address, limit: limit, timeout: timeout, clock: clock)
            }
        }
    }

    extension HTTP.Client.Network {
        static func whole(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            at address: IP.Address?,
            limit: Cardinal,
            timeout: Duration,
            clock: some Clock<Duration>
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            let limit = Int(clamping: limit)
            let endpoint = try Endpoint(request.target, at: address)
            let outgoing = try outgoing(request, to: endpoint)
            let method = request.method
            return try await within(timeout, clock: clock) { () async throws(HTTP.Client.Error) in
                let (connection, status, headers) = try await Connection.open(
                    endpoint,
                    sending: outgoing,
                    answering: method
                )
                var body: [Byte] = []
                do throws(HTTP.Client.Error) {
                    while body.count <= limit, let chunk = try await connection.next() {
                        body.append(contentsOf: chunk.prefix(limit + 1 - body.count))
                    }
                } catch {
                    throw .unreachable
                }
                await connection.close()
                return IETF.RFC.`9110`.Message.Response(status: status, headers: headers, content: body)
            }
        }
    }
#endif
