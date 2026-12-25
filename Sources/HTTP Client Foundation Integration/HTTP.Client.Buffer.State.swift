import Byte
import HTTP
import HTTP_Client
import Synchronization

extension HTTP.Client.Buffer {
    struct State {
        var chunks: [[Byte]] = []
        var size = 0
        var paused = false
        var ended = false
        var failure: HTTP.Client.Error?
        var waiting: [CheckedContinuation<Void, Never>] = []
    }
}

extension HTTP.Client.Buffer.State {
    var ready: Bool { !chunks.isEmpty || ended }

    mutating func wake() -> [CheckedContinuation<Void, Never>] {
        defer { waiting = [] }
        return waiting
    }
}
