public import Byte
public import HTTP
public import IETF_RFC_9110

extension HTTP.Client {
    @frozen public struct Streaming: Sendable {
        public let send:
            @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) ->
                IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>

        public let upload:
            @Sendable (IETF.RFC.`9110`.Message.Request<HTTP.Client.Body>) async throws(HTTP.Client.Error) ->
                IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>

        public init(
            send:
                @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) ->
                IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>,
            upload:
                @escaping @Sendable (IETF.RFC.`9110`.Message.Request<HTTP.Client.Body>) async throws(HTTP.Client.Error) ->
                IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>
        ) {
            self.send = send
            self.upload = upload
        }

        public init(
            send:
                @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) ->
                IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>
        ) {
            self.init(
                send: send,
                upload: { request throws(HTTP.Client.Error) in
                    guard let body = request.content else { return try await send(request.holding(nil)) }
                    let (content, trailers) = try await body.whole()
                    var whole = request.holding(content)
                    whole.trailers = IETF.RFC.`9110`.Message.Trailers(Array(request.trailers) + Array(trailers))
                    return try await send(whole)
                }
            )
        }
    }
}

extension HTTP.Client.Streaming {
    public static func answered(
        by answer:
            @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async ->
            IETF.RFC.`9110`.Message.Response<
                HTTP.Client.Body
            >
    ) -> Self {
        Self { request throws(HTTP.Client.Error) in
            await answer(request)
        }
    }
}
