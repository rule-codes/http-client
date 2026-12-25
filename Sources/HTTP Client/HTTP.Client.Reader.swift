public import Byte
public import HTTP
public import IETF_RFC_9110

extension HTTP.Client {
    @frozen public struct Reader {
        let advance: () async throws(HTTP.Client.Error) -> [Byte]?

        let conclude: () async -> IETF.RFC.`9110`.Message.Trailers

        public init(
            next: @escaping () async throws(HTTP.Client.Error) -> [Byte]?,
            trailers: @escaping () async -> IETF.RFC.`9110`.Message.Trailers = { IETF.RFC.`9110`.Message.Trailers() }
        ) {
            self.advance = next
            self.conclude = trailers
        }
    }
}

extension HTTP.Client.Reader: AsyncIteratorProtocol {
    public typealias Element = [Byte]
    public typealias Failure = HTTP.Client.Error

    public mutating func next() async throws(HTTP.Client.Error) -> [Byte]? {
        try await advance()
    }
}

extension HTTP.Client.Reader {
    public func trailers() async -> IETF.RFC.`9110`.Message.Trailers {
        await conclude()
    }
}
