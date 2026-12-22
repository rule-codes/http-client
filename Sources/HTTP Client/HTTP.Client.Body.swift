public import Byte
public import HTTP

extension HTTP.Client {
    @frozen public struct Body: Sendable {
        let make: @Sendable () -> HTTP.Client.Reader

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
    public init(chunks: [[Byte]]) {
        self.init {
            var rest = ArraySlice(chunks)
            return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                rest.popFirst()
            }
        }
    }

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
