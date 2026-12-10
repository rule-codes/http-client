public import Byte
public import HTTP

extension HTTP.Client {
    @frozen public struct Reader {
        let advance: () async throws(HTTP.Client.Error) -> [Byte]?

        public init(next: @escaping () async throws(HTTP.Client.Error) -> [Byte]?) {
            self.advance = next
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
