public import HTTP

extension HTTP.Client {
    // UNFROZEN: a list of failure kinds that will grow
    public enum Error: Swift.Error, Sendable, Hashable {
        case unreachable
        case malformed
        case interrupted
        case streamedBody
        case unsupportedAddressMechanism(versionFlag: Swift.String)
    }
}
