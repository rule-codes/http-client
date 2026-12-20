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
#endif
