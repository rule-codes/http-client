#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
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
