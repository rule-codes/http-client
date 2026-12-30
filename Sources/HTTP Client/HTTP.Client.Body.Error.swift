public import HTTP

extension HTTP.Client.Body {
    // UNFROZEN: a list of failure kinds that will grow
    public enum Error: Swift.Error, Swift.Hashable {
        case consumed
    }
}
