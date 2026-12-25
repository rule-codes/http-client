public import HTTP

extension HTTP.Client.Body {
    // UNFROZEN: a body may tell more about how it can be read
    public enum Iteration: Swift.Sendable, Swift.Hashable {
        case single

        case multiple
    }
}
