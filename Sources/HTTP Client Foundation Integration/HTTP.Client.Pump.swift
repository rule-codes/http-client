#if canImport(Darwin)
    import Byte
    import Foundation
    import HTTP
    import HTTP_Client

    extension HTTP.Client {
        final class Pump: NSObject, Sendable {
            let space: AsyncStream<Void>

            let free: AsyncStream<Void>.Continuation

            let queue = DispatchQueue(label: "codes.rule.http-client.upload")

            // SAFETY: after `open`, the stream is touched on `queue` only, where its events come too.
            nonisolated(unsafe) let output: OutputStream

            init(_ output: OutputStream) {
                (space, free) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                unsafe self.output = output
                super.init()
            }
        }
    }

    extension HTTP.Client.Pump: StreamDelegate {
        func stream(_ aStream: Foundation.Stream, handle eventCode: Foundation.Stream.Event) {
            if eventCode.contains(.hasSpaceAvailable) { free.yield() }
            if eventCode.contains(.errorOccurred) || eventCode.contains(.endEncountered) { free.finish() }
        }
    }

    extension HTTP.Client.Pump {
        func open() {
            // SAFETY: the stream holds its delegate unowned; `close` holds the pump until it has cleared it.
            unsafe output.delegate = self
            unsafe CFWriteStreamSetDispatchQueue(output as CFWriteStream, queue)
            unsafe output.open()
        }

        func close() {
            queue.async {
                unsafe self.output.delegate = nil
                unsafe self.output.close()
            }
        }

        func write(_ body: HTTP.Client.Body) async throws(HTTP.Client.Error) {
            var reader = body.makeAsyncIterator()
            var ready = space.makeAsyncIterator()
            while let piece = try await reader.next() {
                var unwritten = [UInt8](bitPatterns: piece)[...]
                while !unwritten.isEmpty {
                    guard await ready.next(isolation: #isolation) != nil, !Task.isCancelled else { return }
                    let count = await write(unwritten)
                    guard count > 0 else { return }
                    unwritten = unwritten.dropFirst(count)
                }
            }
            guard !Task.isCancelled else { return }
            guard await reader.trailers().isEmpty else { throw .malformed }
        }

        private func write(_ bytes: ArraySlice<UInt8>) async -> Int {
            await withCheckedContinuation { continuation in
                queue.async {
                    let count = bytes.withUnsafeBufferPointer { bytes in
                        guard let base = bytes.baseAddress else { return 0 }
                        // SAFETY: the stream reads at most `maxLength` bytes, during the call only.
                        return unsafe self.output.write(base, maxLength: bytes.count)
                    }
                    continuation.resume(returning: count)
                }
            }
        }
    }
#endif
