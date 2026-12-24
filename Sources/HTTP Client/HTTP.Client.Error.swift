public import HTTP

extension HTTP.Client {
    // UNFROZEN: a list of failure kinds that will grow
    public enum Error: Swift.Error, Sendable, Equatable {
        case unreachable
        case malformed
        case interrupted
        case unsupportedAddressMechanism(versionFlag: Swift.String)
    }
}
