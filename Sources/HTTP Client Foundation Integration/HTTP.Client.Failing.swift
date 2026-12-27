import HTTP
import HTTP_Client
import Synchronization

extension HTTP.Client {
    final class Failing: Sendable {
        private let report: @Sendable (any Swift.Error) -> Void
        // SAFETY: a lock, because delegate callbacks and cancellation handlers cannot await. It guards one flag.
        private let spent = Mutex(false)

        init(_ report: @escaping @Sendable (any Swift.Error) -> Void) {
            self.report = report
        }
    }
}

extension HTTP.Client.Failing {
    func callAsFunction(_ cause: any Swift.Error) {
        guard first() else { return }
        report(cause)
    }

    #if canImport(Darwin)
        func silence() {
            _ = first()
        }
    #endif

    private func first() -> Bool {
        spent.withLock { spent in
            defer { spent = true }
            return !spent
        }
    }
}
