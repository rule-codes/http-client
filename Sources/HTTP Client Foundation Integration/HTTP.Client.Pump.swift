#if canImport(Darwin)
    import Byte
    import Foundation
    import HTTP
    import HTTP_Client

    extension HTTP.Client {
        final class Pump: NSObject, Sendable {
            let space: AsyncStream<Void>

            let free: AsyncStream<Void>.Continuation

            override init() {
                (space, free) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                super.init()
            }
        }
    }

    extension HTTP.Client.Pump: StreamDelegate {
        func stream(_ aStream: Foundation.Stream, handle eventCode: Foundation.Stream.Event) {
            if eventCode.contains(.hasSpaceAvailable) { free.yield() }
            if eventCode.contains(.errorOccurred) || eventCode.contains(.endEncountered) { free.finish() }
        }

        func write(_ body: HTTP.Client.Body, into output: OutputStream) async throws(HTTP.Client.Error) {
            var reader = body.makeAsyncIterator()
            var ready = space.makeAsyncIterator()
            while let piece = try await reader.next() {
                let bytes = piece.map(\.bitPattern)
                var offset = 0
                while offset < bytes.count {
                    guard await ready.next(isolation: #isolation) != nil, !Task.isCancelled else { return }
                    let count = bytes[offset...].withUnsafeBufferPointer { unwritten in
                        guard let base = unwritten.baseAddress else { return 0 }
                        // SAFETY: the stream reads at most `maxLength` bytes, during the call only.
                        return unsafe output.write(base, maxLength: unwritten.count)
                    }
                    guard count > 0 else { return }
                    offset += count
                }
            }
            guard !Task.isCancelled else { return }
            guard await reader.trailers().isEmpty else { throw .malformed }
        }
    }
#endif
