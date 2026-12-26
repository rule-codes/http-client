public import HTTP

extension HTTP.Client {
    // UNFROZEN: a client may treat the prefix of a host in another way
    public enum Prefix: Sendable, Hashable {
        case written
        case omitted
    }
}
