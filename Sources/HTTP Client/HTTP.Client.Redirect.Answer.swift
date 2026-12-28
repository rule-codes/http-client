public import HTTP
public import IETF_RFC_3986
public import IETF_RFC_9110

extension HTTP.Client.Redirect {
    // UNFROZEN: an answer may tell more about the way to it
    public struct Answer<Content> {
        public let response: IETF.RFC.`9110`.Message.Response<Content>

        public let addresses: [IETF.RFC.`3986`.URI]
    }
}

extension HTTP.Client.Redirect.Answer: Swift.Sendable where Content: Swift.Sendable {}

extension HTTP.Client.Redirect.Answer: Swift.Equatable where Content: Swift.Equatable {}
extension HTTP.Client.Redirect.Answer: Swift.Hashable where Content: Swift.Hashable {}
