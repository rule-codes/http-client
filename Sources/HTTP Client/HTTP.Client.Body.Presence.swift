public import Cardinal
public import HTTP

extension HTTP.Client.Body {
    @frozen public enum Presence: Sendable, Hashable {
        case absent
        case whole
        case streamed(length: Cardinal?)
    }
}
