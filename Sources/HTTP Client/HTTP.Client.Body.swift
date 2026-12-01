public import Byte
public import HTTP

extension HTTP.Client {
    /// The body of a streamed answer: byte chunks in the order they arrive.
    ///
    /// A body is read once. Reading ends with `nil` at the end of the body, or throws
    /// `HTTP.Client.Error` when the body breaks before its end.
    public struct Body: Sendable {
        let make: @Sendable () -> HTTP.Client.Reader

        /// A body that reads from the reader `make` returns.
        public init(_ make: @escaping @Sendable () -> HTTP.Client.Reader) {
            self.make = make
        }
    }
}

extension HTTP.Client.Body: AsyncSequence {
    public typealias Element = [Byte]
    public typealias Failure = HTTP.Client.Error
    public typealias AsyncIterator = HTTP.Client.Reader

    public func makeAsyncIterator() -> HTTP.Client.Reader {
        make()
    }
}

extension HTTP.Client.Body {
    /// A body that is `chunks`, one after the other, and then ends.
    public init(chunks: [[Byte]]) {
        self.init {
            var rest = chunks[...]
            return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                rest.popFirst()
            }
        }
    }

    /// A body that reads from `sequence` and fails as `sequence` fails.
    public init<Chunks: AsyncSequence & Sendable>(
        _ sequence: Chunks
    ) where Chunks.Element == [Byte], Chunks.Failure == HTTP.Client.Error {
        self.init {
            var iterator = sequence.makeAsyncIterator()
            return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                try await iterator.next(isolation: #isolation)
            }
        }
    }

    /// A body that reads from `sequence`, which does not fail.
    public init<Chunks: AsyncSequence & Sendable>(
        _ sequence: Chunks
    ) where Chunks.Element == [Byte], Chunks.Failure == Never {
        self.init {
            var iterator = sequence.makeAsyncIterator()
            return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                await iterator.next(isolation: #isolation)
            }
        }
    }
}
