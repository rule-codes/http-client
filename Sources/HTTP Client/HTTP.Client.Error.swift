public import HTTP

extension HTTP.Client {
    @frozen public enum Error: Swift.Error, Sendable, Equatable {
        case unreachable
        case malformed
        case interrupted
    }
}
