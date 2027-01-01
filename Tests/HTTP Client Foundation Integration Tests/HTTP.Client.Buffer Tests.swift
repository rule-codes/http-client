import Byte
import HTTP
import HTTP_Client
import Standard_Library_Extensions_Test_Support
import Synchronization
import Testing

@testable import HTTP_Client_Foundation_Integration

extension HTTP.Client {
    @Suite struct Buffering {}
}

extension HTTP.Client.Buffering {
    @Suite(.hang) struct Test {
        final class Sender: Sendable {
            // SAFETY: a lock, because the buffer's closures cannot await; each access appends or reads.
            let calls = Mutex<[String]>([])

            func buffer() -> HTTP.Client.Buffer {
                HTTP.Client.Buffer(
                    high: 10,
                    low: 4,
                    pause: { self.calls.withLock { $0.append("pause") } },
                    resume: { self.calls.withLock { $0.append("resume") } },
                    stop: { self.calls.withLock { $0.append("stop") } },
                    cancelled: { self.calls.withLock { $0.append("cancelled") } }
                )
            }

            var made: [String] { calls.withLock { $0 } }
        }

        static func chunk(_ count: Int) -> [Byte] { Array(repeating: Byte(bitPattern: 0x61), count: count) }

        @Test func `the sender is paused above the high mark and goes on at the low one`() async throws {
            let sender = Sender()
            let buffer = sender.buffer()
            buffer.append(Self.chunk(6))
            #expect(sender.made == [])
            buffer.append(Self.chunk(6))
            buffer.append(Self.chunk(2))
            #expect(sender.made == ["pause"])
            #expect(try await buffer.next()?.count == 6)
            #expect(sender.made == ["pause"])
            #expect(try await buffer.next()?.count == 6)
            #expect(sender.made == ["pause", "resume"])
            #expect(try await buffer.next()?.count == 2)
        }

        @Test func `the chunks that arrived are read before the end, and before the failure`() async throws {
            let buffer = Sender().buffer()
            buffer.append(Self.chunk(1))
            buffer.end(.interrupted)
            buffer.end()
            buffer.append(Self.chunk(9))
            #expect(try await buffer.next()?.count == 1)
            await #expect(throws: HTTP.Client.Error.interrupted) { _ = try await buffer.next() }
        }

        @Test func `a reader that waits is woken by the next chunk and by the end`() async throws {
            let buffer = Sender().buffer()
            let first = Task.immediate { try await buffer.next()?.count }
            buffer.append(Self.chunk(3))
            #expect(try await first.value == 3)
            let last = Task.immediate { try await buffer.next()?.count }
            buffer.end()
            #expect(try await last.value == nil)
        }

        @Test func `cancelling the reading task is told and stops the sender`() async {
            let sender = Sender()
            let buffer = sender.buffer()
            let reading = Task { () async -> HTTP.Client.Error? in
                do throws(HTTP.Client.Error) {
                    _ = try await buffer.next()
                    return nil
                } catch {
                    return error
                }
            }
            reading.cancel()
            #expect(await reading.value == .interrupted)
            #expect(sender.made == ["cancelled", "stop"])
        }
    }
}
