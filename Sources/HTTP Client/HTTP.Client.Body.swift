public import Byte
public import Cardinal
public import HTTP
package import IETF_RFC_9110

extension HTTP.Client {
    @frozen public struct Body: Sendable {
        let make: @Sendable () -> HTTP.Client.Reader

        public let iteration: HTTP.Client.Body.Iteration

        public let length: Cardinal?

        public init(
            iteration: HTTP.Client.Body.Iteration = .single,
            length: Cardinal? = nil,
            _ make: @escaping @Sendable () -> HTTP.Client.Reader
        ) {
            self.iteration = iteration
            self.length = length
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
    package func whole() async throws(HTTP.Client.Error) -> (content: [Byte], trailers: IETF.RFC.`9110`.Message.Trailers) {
        var reader = make()
        var content: [Byte] = []
        while let chunk = try await reader.next() {
            content.append(contentsOf: chunk)
        }
        return (content, await reader.trailers())
    }
}

extension HTTP.Client.Body {
    public init(chunks: [[Byte]]) {
        self.init(iteration: .multiple) {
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
