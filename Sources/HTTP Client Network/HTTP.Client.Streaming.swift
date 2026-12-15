#if AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import AsyncHTTPClient
    import Byte
    public import HTTP
    public import HTTP_Client
    import NIOCore
    import NIOHTTP1
    import IETF_RFC_9110

    extension HTTP.Client.Streaming {
        public static func network(timeout: Duration) -> Self {
            network(timeout: timeout, clock: ContinuousClock())
        }

        public static func network(
            timeout: Duration,
            clock: some Clock<Duration>
        ) -> Self {
            Self { request throws(HTTP.Client.Error) in
                let outgoing = try HTTP.Client.Network.outgoing(request)
                let deadline = NIODeadline.now() + .nanoseconds(HTTP.Client.Network.nanoseconds(timeout))
                let response: HTTPClientResponse
                do {
                    response = try await withThrowingTaskGroup(of: HTTPClientResponse?.self) { group in
                        group.addTask {
                            try await HTTP.Client.Network.streaming.execute(outgoing, deadline: deadline)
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
                let chunks = response.body
                return IETF.RFC.`9110`.Message.Response(
                    status: .init(Int(response.status.code)),
                    headers: HTTP.Client.Network.headers(response.headers),
                    content: HTTP.Client.Body {
                        var iterator = chunks.makeAsyncIterator()
                        return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                            do {
                                guard let chunk = try await iterator.next(isolation: #isolation) else { return nil }
                                return chunk.readableBytesView.map(Byte.init(bitPattern:))
                            } catch {
                                throw .interrupted
                            }
                        }
                    }
                )
            }
        }
    }
#elseif Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    public import HTTP
    public import HTTP_Client
    import IETF_RFC_9110

    extension HTTP.Client.Streaming {
        public static func network(timeout: Duration) -> Self {
            network(timeout: timeout, clock: ContinuousClock())
        }

        public static func network(
            timeout: Duration,
            clock: some Clock<Duration>
        ) -> Self {
            Self { request throws(HTTP.Client.Error) in
                let endpoint = try HTTP.Client.Network.Endpoint(request.target)
                let outgoing = try HTTP.Client.Network.outgoing(request, to: endpoint)
                let method = request.method
                let (connection, status, headers) = try await HTTP.Client.Network.within(timeout, clock: clock) {
                    () async throws(HTTP.Client.Error) in
                    try await HTTP.Client.Network.Connection.open(endpoint, sending: outgoing, answering: method)
                }
                return IETF.RFC.`9110`.Message.Response(
                    status: status,
                    headers: headers,
                    content: HTTP.Client.Body {
                        HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                            try await connection.next()
                        }
                    }
                )
            }
        }
    }
#endif
