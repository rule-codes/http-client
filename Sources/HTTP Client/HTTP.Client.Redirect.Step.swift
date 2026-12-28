public import HTTP
public import IETF_RFC_3986
public import IETF_RFC_9110

extension HTTP.Client.Redirect {
    // UNFROZEN: a step may tell more about a redirect
    public struct Step: Swift.Sendable {
        public let from: IETF.RFC.`3986`.URI

        public let to: IETF.RFC.`3986`.URI

        public let status: IETF.RFC.`9110`.Status

        public let method: IETF.RFC.`9110`.Method
    }
}

extension HTTP.Client.Redirect.Step: Swift.Equatable {}
extension HTTP.Client.Redirect.Step: Swift.Hashable {}
