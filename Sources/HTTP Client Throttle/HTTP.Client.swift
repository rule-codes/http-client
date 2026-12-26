#if Throttle
    public import Cardinal
    public import Clock_Concurrency
    public import Clock_Throttle
    public import HTTP
    public import HTTP_Client
    public import Throttle

    extension HTTP.Client {
        public func limited<Key: Hashable & Sendable, Timer: Clock.`Protocol`>(
            by limiter: Clock.Limiter<Key, Timer>,
            for key: Key
        ) -> Self where Timer.Duration == Swift.Duration {
            let admit: @Sendable () async throws(HTTP.Client.Error) -> Void = { () async throws(HTTP.Client.Error) in
                do throws(Clock.Limiter<Key, Timer>.Error) {
                    try await limiter.admission(for: key)
                } catch {
                    switch error {
                    case .cancelled: throw .interrupted
                    case .impossible: throw .unreachable
                    }
                }
            }
            return wrapped { client in
                Self(
                    send: { request throws(HTTP.Client.Error) in
                        try await admit()
                        return try await client.send(request)
                    },
                    streaming: HTTP.Client.Streaming(
                        send: { request throws(HTTP.Client.Error) in
                            try await admit()
                            return try await client.stream(request)
                        },
                        upload: { request throws(HTTP.Client.Error) in
                            try await admit()
                            return try await client.stream(uploading: request)
                        }
                    )
                )
            }
        }

        public func limited<Timer: Clock.`Protocol`>(
            to limits: [Throttle],
            clock: Timer
        ) -> Self where Timer.Duration == Swift.Duration {
            limited(by: Clock.Limiter<HTTP.Client.Whole, Timer>(limits, clock: clock), for: HTTP.Client.Whole())
        }
    }

    extension HTTP.Client {
        public func retrying<Timer: Clock.`Protocol`>(
            limit: Cardinal,
            backoff: Throttle.Backoff,
            clock: Timer
        ) -> Self where Timer.Duration == Swift.Duration {
            let retry = HTTP.Client.Retry(retry: Clock.Retry(limit: limit, backoff: backoff), clock: clock)
            return wrapped { client in
                Self(
                    send: { request throws(HTTP.Client.Error) in
                        try await retry.response(to: request) { request throws(HTTP.Client.Error) in try await client.send(request) }
                    },
                    streaming: HTTP.Client.Streaming(
                        send: { request throws(HTTP.Client.Error) in
                            try await retry.response(to: request) { request throws(HTTP.Client.Error) in try await client.stream(request) }
                        },
                        upload: client.streaming.upload
                    )
                )
            }
        }
    }
#endif
