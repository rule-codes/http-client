public import HTTP
public import IETF_RFC_3986

extension HTTP.Client.Redirect {
    // UNFROZEN: a list of refusal kinds that will grow
    public enum Error: Swift.Error, Swift.Sendable, Swift.Equatable {
        case relative
        case location
        case insecure(IETF.RFC.`3986`.URI)
        case origin(IETF.RFC.`3986`.URI)
        case circle
        case limit
        case client(HTTP.Client.Error)
    }
}

extension HTTP.Client.Redirect.Error: Swift.Hashable {}
