public import Byte
public import HTTP
public import IETF_RFC_9110

extension HTTP.Client {
    @frozen public struct Streaming: Sendable {
        public let send:
            @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) ->
                IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>

        public init(
            send:
                @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) ->
                IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>
        ) {
            self.send = send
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
