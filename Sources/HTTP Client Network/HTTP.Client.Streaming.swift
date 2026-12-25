#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    public import Clock_Concurrency
    public import HTTP
    public import HTTP_Client
    import IETF_RFC_9110

    extension HTTP.Client.Streaming {
        public static func network(timeout: Duration) -> Self {
            network(timeout: timeout, clock: ContinuousClock())
        }

        public static func network(
            timeout: Duration,
            clock: some Clock.`Protocol`<Duration>
        ) -> Self {
            let send:
                @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) ->
                    IETF.RFC.`9110`.Message.Response<HTTP.Client.Body> = { request throws(HTTP.Client.Error) in
                        let endpoint = try HTTP.Client.Network.Endpoint(request.target)
                        let outgoing = try HTTP.Client.Network.outgoing(request, to: endpoint)
                        let method = request.method
                        let (connection, status, headers) = try await HTTP.Client.Network.within(timeout, clock: clock) {
                            () async throws(HTTP.Client.Error) in
                            let connection = try await HTTP.Client.Network.Connection.open(endpoint, sending: outgoing, answering: method)
                            let (status, headers) = try await connection.answered()
                            return (connection, status, headers)
                        }
                        return response(over: connection, status: status, headers: headers)
                    }
            return Self(
                send: send,
                upload: { request throws(HTTP.Client.Error) in
                    guard let body = request.content else { return try await send(request.holding(nil)) }
                    let endpoint = try HTTP.Client.Network.Endpoint(request.target)
                    let (head, upload) = try HTTP.Client.Network.outgoing(uploading: request, body, to: endpoint)
                    let method = request.method
                    let connection = try await HTTP.Client.Network.within(timeout, clock: clock) {
                        () async throws(HTTP.Client.Error) in
                        try await HTTP.Client.Network.Connection.open(endpoint, sending: head, answering: method)
                    }
                    let sent = await connection.send(upload, timeout: timeout, clock: clock)
                    do throws(HTTP.Client.Error) {
                        let (status, headers) = try await HTTP.Client.Network.within(timeout, clock: clock, after: sent) {
                            () async throws(HTTP.Client.Error) in
                            try await connection.answered()
                        }
                        return response(over: connection, status: status, headers: headers)
                    } catch {
                        await connection.close()
                        throw await connection.failure ?? error
                    }
                }
            )
        }

        private static func response(
            over connection: HTTP.Client.Network.Connection,
            status: IETF.RFC.`9110`.Status,
            headers: IETF.RFC.`9110`.Message.Headers
        ) -> IETF.RFC.`9110`.Message.Response<HTTP.Client.Body> {
            IETF.RFC.`9110`.Message.Response(
                status: status,
                headers: headers,
                content: HTTP.Client.Body {
                    HTTP.Client.Reader(
                        next: { () async throws(HTTP.Client.Error) -> [Byte]? in
                            try await connection.next()
                        },
                        trailers: { await connection.trailers }
                    )
                }
            )
        }
    }
#endif
