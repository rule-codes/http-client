#if Throttle
    import Byte
    import Cardinal
    import Clock_Concurrency
    import Clock_Throttle
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    import Throttle

    extension HTTP.Client {
        struct Retry<Timer: Clock.`Protocol`>: Sendable where Timer.Duration == Swift.Duration {
            let retry: Clock.Retry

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

        func asked(_ headers: IETF.RFC.`9110`.Message.Headers) -> Swift.Duration? {
            guard let value = headers[.retryAfter].first else { return nil }
            guard let seconds = Int64(value.text), seconds >= 0 else { return nil }
            return .seconds(seconds)
        }

        func response<Content>(
            to request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            from send: @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<Content>
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<Content> {
            do throws(Clock.Retry.Error<HTTP.Client.Error>) {
                return try await retry.run(on: clock) { () throws(HTTP.Client.Error) in
                    try await send(request)
                } again: { outcome in
                    do throws(HTTP.Client.Error) {
                        let response = try outcome()
                        guard repeats(request, refusedWith: response.status) else { return .done }
                        guard let delay = asked(response.headers) else { return .again }
                        return .after(delay)
                    } catch {
                        return .done
                    }
                }
            } catch {
                switch error {
                case .failed(let failure): throw failure
                case .cancelled: throw .interrupted
                }
            }
        }
    }
#endif
