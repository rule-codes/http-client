#if AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import AsyncHTTPClient
    import Byte
    public import HTTP
    public import HTTP_Client
    import NIOCore
    import NIOHTTP1
    import IETF_RFC_9110

    extension HTTP.Client.Streaming {
        /// A streaming client over the network that waits for the status and headers on the continuous clock.
        public static func network(timeout: Duration) -> Self {
            network(timeout: timeout, clock: ContinuousClock())
        }

        /// A streaming client over the network.
        ///
        /// `timeout` is the longest wait for the status and headers. The body has no limit of time or size.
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
#endif
