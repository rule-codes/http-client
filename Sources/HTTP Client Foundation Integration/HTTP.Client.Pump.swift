#if canImport(Darwin)
    import Byte
    import Foundation
    import HTTP
    import HTTP_Client

    extension HTTP.Client {
        actor Pump {
            private let queue = DispatchSerialQueue(label: "codes.rule.http-client.upload")

            private let signal = Signal()

            private let output: OutputStream

            init(_ output: sending OutputStream) {
                self.output = output
            }
        }
    }

    extension HTTP.Client.Pump {
        nonisolated var unownedExecutor: UnownedSerialExecutor { unsafe queue.asUnownedSerialExecutor() }

        func open() {
            // SAFETY: the stream holds its delegate unowned; the pump holds both, and `close` clears it.
            unsafe output.delegate = signal
            CFWriteStreamSetDispatchQueue(output as CFWriteStream, queue)
            output.open()
        }

        func close() {
            unsafe output.delegate = nil
            output.close()
        }

        func write(_ body: HTTP.Client.Body) async throws(HTTP.Client.Error) {
            var reader = body.makeAsyncIterator()
            var ready = signal.space.makeAsyncIterator()
            while let piece = try await reader.next() {
                var unwritten = [UInt8](bitPatterns: piece)[...]
                while !unwritten.isEmpty {
                    guard await ready.next(isolation: #isolation) != nil, !Task.isCancelled else { return }
                    let count = write(unwritten)
                    guard count > 0 else { return }
                    unwritten = unwritten.dropFirst(count)
                }
            }
            guard !Task.isCancelled else { return }
            guard await reader.trailers().isEmpty else { throw .malformed }
        }

        private func write(_ bytes: ArraySlice<UInt8>) -> Int {
            bytes.withUnsafeBufferPointer { bytes in
                guard let base = bytes.baseAddress else { return 0 }
                // SAFETY: the stream reads at most `maxLength` bytes, during the call only.
                return unsafe output.write(base, maxLength: bytes.count)
            }
        }
    }
#endif
