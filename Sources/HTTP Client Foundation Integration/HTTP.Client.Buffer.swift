import Byte
import HTTP
import HTTP_Client
import Synchronization

extension HTTP.Client {
    final class Buffer: Sendable {
        let high: Int

        let low: Int

        let pause: @Sendable () -> Void

        let resume: @Sendable () -> Void

        let stop: @Sendable () -> Void

        let cancelled: @Sendable () -> Void

        // SAFETY: a lock, because the sender appends from a delegate queue that cannot await. Each access moves one chunk.
        let state = Mutex(State())

        init(
            high: Int = 64 * 1024,
            low: Int = 16 * 1024,
            pause: @escaping @Sendable () -> Void,
            resume: @escaping @Sendable () -> Void,
            stop: @escaping @Sendable () -> Void,
            cancelled: @escaping @Sendable () -> Void
        ) {
            self.high = high
            self.low = low
            self.pause = pause
            self.resume = resume
            self.stop = stop
            self.cancelled = cancelled
        }
    }
}

extension HTTP.Client.Buffer {

    func append(_ chunk: [Byte]) {
        let woken = state.withLock { state in
            guard !state.ended else { return [CheckedContinuation<Void, Never>]() }
            state.chunks.append(chunk)
            state.size &+= chunk.count
            if !state.paused, state.size > high {
                state.paused = true
                pause()
            }
            return state.wake()
        }
        resume(woken)
    }

    func end(_ failure: HTTP.Client.Error? = nil) {
        let woken = state.withLock { state in
            guard !state.ended else { return [CheckedContinuation<Void, Never>]() }
            state.ended = true
            state.failure = failure
            return state.wake()
        }
        resume(woken)
    }

    private func resume(_ woken: [CheckedContinuation<Void, Never>]) {
        for continuation in woken { continuation.resume() }
    }

    func next() async throws(HTTP.Client.Error) -> [Byte]? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let ready = state.withLock { state in
                    if !state.ready { state.waiting.append(continuation) }
                    return state.ready
                }
                if ready { continuation.resume() }
            }
        } onCancel: {
            cancelled()
            end(.interrupted)
            stop()
        }
        if Task.isCancelled { throw .interrupted }
        let (chunk, failure) = state.withLock { state -> ([Byte]?, HTTP.Client.Error?) in
            guard !state.chunks.isEmpty else { return (nil, state.failure) }
            let chunk = state.chunks.removeFirst()
            state.size &-= chunk.count
            if state.paused, state.size <= low {
                state.paused = false
                resume()
            }
            return (chunk, nil)
        }
        if let failure { throw failure }
        return chunk
    }
}
