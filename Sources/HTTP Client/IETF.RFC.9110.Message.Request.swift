import HTTP
package import IETF_RFC_9110

extension IETF.RFC.`9110`.Message.Request {
    package func holding<Other>(_ content: Other?) -> IETF.RFC.`9110`.Message.Request<Other> {
        IETF.RFC.`9110`.Message.Request<Other>(
            method: method,
            target: target,
            headers: headers,
            content: content,
            trailers: trailers
        )
    }
}
