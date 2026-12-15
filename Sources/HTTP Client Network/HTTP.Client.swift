#if AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import AsyncHTTPClient
    import Byte
    public import Cardinal
    public import HTTP
    public import HTTP_Client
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
            let limit = Int(clamping: limit)
            return Self(
                send: { request throws(HTTP.Client.Error) in
                    let outgoing = try Network.outgoing(request)
                    let deadline = NIODeadline.now() + .nanoseconds(Network.nanoseconds(timeout))
                    do {
                        return try await withThrowingTaskGroup(of: IETF.RFC.`9110`.Message.Response<[Byte]>?.self) { group in
                            group.addTask {
                                let response = try await Network.streaming.execute(outgoing, deadline: deadline)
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
                                    headers: Network.headers(response.headers),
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
                },
                streaming: .network(timeout: timeout, clock: clock)
            )
        }
    }
#elseif Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    public import Cardinal
    public import HTTP
    public import HTTP_Client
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
            let limit = Int(clamping: limit)
            return Self(
                send: { request throws(HTTP.Client.Error) in
                    let endpoint = try Network.Endpoint(request.target)
                    let outgoing = try Network.outgoing(request, to: endpoint)
                    let method = request.method
                    return try await Network.within(timeout, clock: clock) { () async throws(HTTP.Client.Error) in
                        let (connection, status, headers) = try await Network.Connection.open(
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
                },
                streaming: .network(timeout: timeout, clock: clock)
            )
        }
    }
#endif
