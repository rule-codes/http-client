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
                let data = Data(piece.map(\.bitPattern))
                var offset = 0
                while offset < data.count {
                    guard await ready.next(isolation: #isolation) != nil, !Task.isCancelled else { throw .interrupted }
                    let count = unsafe data.withUnsafeBytes { buffer in
                        guard let base = buffer.baseAddress else { return 0 }
                        return unsafe output.write(
                            // SAFETY: `offset` stays below the buffer's count.
                            base.advanced(by: offset).assumingMemoryBound(to: UInt8.self),
                            maxLength: buffer.count - offset
                        )
                    }
                    guard count > 0 else { throw .interrupted }
                    offset += count
                }
            }
            guard !Task.isCancelled else { throw .interrupted }
            guard await reader.trailers().isEmpty else { throw .malformed }
        }
    }
#endif
