public import Byte
public import Cardinal
public import HTTP
public import IETF_RFC_3986
import IETF_RFC_6454
public import IETF_RFC_9110

extension HTTP.Client {
    // UNFROZEN: a policy may state more rules
    public struct Redirect: Swift.Sendable {
        public let limit: Cardinal

        public let crossOrigin: Swift.Bool

        public let insecure: Swift.Bool

        public let admits: @Sendable (HTTP.Client.Redirect.Step) async -> Swift.Bool

        public init(
            limit: Cardinal,
            crossOrigin: Swift.Bool = false,
            insecure: Swift.Bool = false,
            admits: @escaping @Sendable (HTTP.Client.Redirect.Step) async -> Swift.Bool = { _ in true }
        ) {
            self.limit = limit
            self.crossOrigin = crossOrigin
            self.insecure = insecure
            self.admits = admits
        }
    }
}

extension HTTP.Client.Redirect {
    package static let statuses: Swift.Set<IETF.RFC.`9110`.Status> = [
        .movedPermanently, .found, .seeOther, .temporaryRedirect, .permanentRedirect,
    ]

    static let credentials: [IETF.RFC.`9110`.Field.Name] = [
        .authorization,
        .init(unchecked: "Cookie"),
        .init(unchecked: "Proxy-Authorization"),
    ]

    static let contentFields: [IETF.RFC.`9110`.Field.Name] = [
        .contentEncoding,
        .contentLanguage,
        .contentLocation,
        .contentType,
        .contentLength,
        .transferEncoding,
        .lastModified,
        .init(unchecked: "Content-Digest"),
        .init(unchecked: "Digest"),
    ]

    static func method(
        after status: IETF.RFC.`9110`.Status,
        of method: IETF.RFC.`9110`.Method
    ) -> IETF.RFC.`9110`.Method {
        switch status {
        case .movedPermanently, .found: method == .post ? .get : method
        case .seeOther: method == .head ? .head : .get
        default: method
        }
    }

    static func withoutFragment(_ address: IETF.RFC.`3986`.URI) -> IETF.RFC.`3986`.URI {
        address.fragment == nil ? address : address.settingFragment(nil)
    }

    static func shareOrigin(_ first: IETF.RFC.`3986`.URI, _ second: IETF.RFC.`3986`.URI) -> Swift.Bool {
        guard let first = origin(of: first), let second = origin(of: second) else { return false }
        return first == second
    }

    static func origin(of address: IETF.RFC.`3986`.URI) -> IETF.RFC.`6454`.Origin.Triple? {
        guard let scheme = address.scheme, let host = address.host, host != .registeredName(""), address.unheldPort == nil else {
            return nil
        }
        return IETF.RFC.`6454`.Origin.Triple(scheme: scheme, host: host, port: address.port)
    }

    package func follow<Content, Failure: Swift.Error>(
        _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
        sending send: (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(Failure) -> IETF.RFC.`9110`.Message.Response<Content>,
        refusing refuse: (HTTP.Client.Redirect.Error) -> Failure
    ) async throws(Failure) -> HTTP.Client.Redirect.Answer<Content> {
        guard case .resource(let given) = request.target else { throw refuse(.relative) }
        let start = Self.withoutFragment(given)
        var address = start
        var request = request
        request.target = .resource(start)
        var addresses = [start]
        var sent: [(method: IETF.RFC.`9110`.Method, address: IETF.RFC.`3986`.URI)] = []
        var followed: Cardinal = 0
        while true {
            let response = try await send(request)
            guard Self.statuses.contains(response.status), let location = response.headers[.location].first else {
                return HTTP.Client.Redirect.Answer(response: response, addresses: addresses)
            }
            let next: IETF.RFC.`3986`.URI
            do throws(IETF.RFC.`3986`.Error) {
                next = Self.withoutFragment(try address.resolve(location.description))
            } catch {
                throw refuse(.location)
            }
            if !insecure, address.scheme?.isSecure == true, next.scheme?.isSecure != true { throw refuse(.insecure(next)) }
            if !crossOrigin, !Self.shareOrigin(start, next) { throw refuse(.origin(next)) }
            sent.append((method: request.method, address: address))
            let method = Self.method(after: response.status, of: request.method)
            if sent.contains(where: { $0.method == method && $0.address == next }) { throw refuse(.circle) }
            guard followed < limit else { throw refuse(.limit) }
            let step = HTTP.Client.Redirect.Step(from: address, to: next, status: response.status, method: method)
            guard await admits(step) else {
                return HTTP.Client.Redirect.Answer(response: response, addresses: addresses)
            }
            if method != request.method {
                request.method = method
                request.content = nil
                request.trailers = IETF.RFC.`9110`.Message.Trailers()
                for name in Self.contentFields { request.headers.remove(name) }
            }
            if !Self.shareOrigin(address, next) { request.headers.remove(.host) }
            if !Self.shareOrigin(start, next) {
                for name in Self.credentials { request.headers.remove(name) }
            }
            address = next
            request.target = .resource(next)
            addresses.append(next)
            followed = followed.add.saturating(.one)
        }
    }
}

extension HTTP.Client {
    public func send(
        _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
        following redirect: HTTP.Client.Redirect
    ) async throws(HTTP.Client.Redirect.Error) -> HTTP.Client.Redirect.Answer<[Byte]> {
        try await redirect.follow(
            request,
            sending: { request throws(HTTP.Client.Redirect.Error) in
                do throws(HTTP.Client.Error) {
                    return try await send(request)
                } catch {
                    throw .client(error)
                }
            },
            refusing: { $0 }
        )
    }

    public func stream(
        _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
        following redirect: HTTP.Client.Redirect
    ) async throws(HTTP.Client.Redirect.Error) -> HTTP.Client.Redirect.Answer<HTTP.Client.Body> {
        try await redirect.follow(
            request,
            sending: { request throws(HTTP.Client.Redirect.Error) in
                do throws(HTTP.Client.Error) {
                    return try await stream(request)
                } catch {
                    throw .client(error)
                }
            },
            refusing: { $0 }
        )
    }
}
