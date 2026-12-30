public import Cardinal
public import HTTP

extension HTTP.Client.Body {
    @frozen public enum Presence: Hashable {
        case absent
        case whole
        case streamed(length: Cardinal?)
    }
}
