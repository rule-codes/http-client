#if Throttle
    import Byte
    import Cardinal
    import Clock_Concurrency
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    import Throttle

    extension HTTP.Client {
        struct Retry<Timer: Clock.`Protocol`>: Sendable where Timer.Duration == Swift.Duration {
            let limit: Cardinal

            let backoff: Throttle.Backoff

            let clock: Timer
        }
    }

    extension HTTP.Client.Retry {
        static var key: IETF.RFC.`9110`.Field.Name { .init(unchecked: "Idempotency-Key") }

        func repeats(_ request: IETF.RFC.`9110`.Message.Request<[Byte]>, refusedWith status: IETF.RFC.`9110`.Status) -> Bool {
            if status.code == 429 { return true }
            guard status.isServerError else { return false }
            return request.method.isIdempotent || !request.headers[Self.key].isEmpty
        }

        func delay(after strikes: Cardinal, asked headers: IETF.RFC.`9110`.Message.Headers) -> Swift.Duration? {
            guard let value = headers[.retryAfter].first else { return backoff.delay(after: strikes) }
            guard let seconds = Int64(value.text), seconds >= 0 else { return backoff.delay(after: strikes) }
            let asked = Swift.Duration.seconds(seconds)
            return asked > backoff.ceiling ? nil : asked
        }

        func response<Content>(
            to request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            from send: @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<Content>
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<Content> {
            var strikes = Cardinal.zero
            while true {
                let response = try await send(request)
                guard strikes < limit, repeats(request, refusedWith: response.status) else { return response }
                strikes += .one
                guard let delay = delay(after: strikes, asked: response.headers) else { return response }
                do {
                    try await clock.sleep(for: delay)
                } catch {
                    throw .interrupted
                }
            }
        }
    }
#endif
