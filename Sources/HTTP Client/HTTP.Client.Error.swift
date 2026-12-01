public import HTTP

extension HTTP.Client {
    public enum Error: Swift.Error, Sendable, Equatable {
        case unreachable
        case malformed
        /// A streamed answer began, and its body ended before its end.
        case interrupted
    }
}
