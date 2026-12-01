public import Byte
public import HTTP

extension HTTP.Client {
    /// The reader of one `HTTP.Client.Body`: each step gives the next chunk.
    public struct Reader {
        let advance: () async throws(HTTP.Client.Error) -> [Byte]?

        /// A reader whose every step is `next`: a chunk, `nil` at the end of the body, or a failure.
        ///
        /// `next` runs on the reader's task, so cancelling that task cancels what `next` awaits.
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
