#if ServerSentEvents
    public import Byte
    public import Clock_Concurrency
    public import HTTP
    public import HTTP_Client
    public import IETF_RFC_9110
    public import WHATWG_HTML
    public import WHATWG_HTML_Server_Sent_Events

    extension WHATWG.HTML.Event.Source {
        // UNFROZEN: a connection may state more settings
        public struct Connection: Sendable {
            let client: HTTP.Client

            let request: IETF.RFC.`9110`.Message.Request<[Byte]>

            let source: WHATWG.HTML.Event.Source

            let redirect: HTTP.Client.Redirect?

            let pause: Pause

            let silence: Duration?

            let clock: Clock.`Any`<Duration>

            let random: any RandomNumberGenerator & Sendable

            public init(
                over client: HTTP.Client,
                _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
                from source: WHATWG.HTML.Event.Source = WHATWG.HTML.Event.Source(),
                following redirect: HTTP.Client.Redirect? = nil,
                pause: Pause = Pause(),
                silence: Duration? = nil,
                clock: some Clock.`Protocol`<Duration> = ContinuousClock(),
                random: some RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()
            ) {
                self.client = client
                self.request = request
                self.source = source
                self.redirect = redirect
                self.pause = pause
                self.silence = silence
                self.clock = Clock.`Any`(clock)
                self.random = random
            }
        }
    }

    extension WHATWG.HTML.Event.Source.Connection: AsyncSequence {
        public typealias Element = Update

        public typealias Failure = WHATWG.HTML.Event.Source.Connection.Error

        public typealias AsyncIterator = Iterator

        public func makeAsyncIterator() -> Iterator {
            Iterator(self)
        }
    }

    extension WHATWG.HTML.Event.Source.Connection {
        func answer(
            to request: IETF.RFC.`9110`.Message.Request<[Byte]>
        ) async throws(HTTP.Client.Redirect.Error) -> IETF.RFC.`9110`.Message.Response<HTTP.Client.Body> {
            if let redirect { return try await client.stream(request, following: redirect).response }
            do throws(HTTP.Client.Error) {
                return try await client.stream(request)
            } catch {
                throw .client(error)
            }
        }

        func heard<Value: Sendable, Failure: Swift.Error>(
            _ operation: @escaping @Sendable () async throws(Failure) -> Value
        ) async throws(Failure) -> Value? {
            guard let silence, silence < HTTP.Client.century else { return try await operation() }
            do throws(Clock.Interruption<Failure>) {
                return try await clock.within(silence, operation)
            } catch {
                switch error {
                case .expired: return nil
                case .failed(let error): throw error
                }
            }
        }
    }
#endif
