#if Public
    public import Byte
    public import Domain_Name_System
    import Domain_Name_System_IETF_RFC_3986
    import Either
    public import HTTP
    public import HTTP_Client
    public import IP_Address
    import IETF_RFC_1035
    import IETF_RFC_6761
    public import IETF_RFC_3986
    import IETF_RFC_6890
    public import IETF_RFC_9110

    extension HTTP.Client {
        // UNFROZEN: a record of limits still being designed
        public struct Public: Sendable {
            let connect: @Sendable (IP.Address) -> HTTP.Client
            public let redirects: Cardinal
            public let size: Index<Byte>.Count
            public let media: [IETF.RFC.`9110`.MediaType]
            let resolve: @Sendable (IETF.RFC.`3986`.URI.Host) async throws(Error) -> [IP.Address]

            public init<Resolver: DNS.Resolver.`Protocol`>(
                connect: @escaping @Sendable (IP.Address) -> HTTP.Client,
                resolver: Resolver,
                redirects: Cardinal,
                size: Index<Byte>.Count,
                media: [IETF.RFC.`9110`.MediaType]
            ) {
                self.connect = connect
                self.redirects = redirects
                self.size = size
                self.media = media
                self.resolve = { host throws(Error) in
                    do throws(Either<IETF.RFC.`1035`.Domain.Error, Resolver.Failure>) {
                        return try await resolver.addresses(of: host)
                    } catch {
                        switch error {
                        case .left: throw .malformed
                        case .right: throw .unresolved
                        }
                    }
                }
            }
        }
    }

    extension HTTP.Client.Public {
        public func send(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>
        ) async throws(Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            guard case .resource(let address) = request.target else { throw .malformed }
            let checked = try await destination(of: address)
            do throws(HTTP.Client.Error) {
                return try await connect(checked).send(request)
            } catch {
                throw .client(error)
            }
        }

        public func get(
            _ address: IETF.RFC.`3986`.URI,
            headers: IETF.RFC.`9110`.Message.Headers = []
        ) async throws(Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            var address = address
            var headers = headers
            let origin = Origin(address)
            var followed: Cardinal = 0
            while true {
                if Origin(address) != origin {
                    for name in Self.credentials { headers.remove(name) }
                }
                let response = try await send(
                    IETF.RFC.`9110`.Message.Request<[Byte]>(
                        method: .get,
                        target: .resource(address.settingFragment(nil)),
                        headers: headers
                    )
                )
                guard Self.redirections.contains(response.status) else {
                    return try accepted(response)
                }
                guard let location = response.headers[.location].first else { throw .malformed }
                guard followed < redirects else { throw .redirects }
                followed += 1
                do throws(IETF.RFC.`3986`.Error) {
                    address = try address.resolve(location.description)
                } catch {
                    throw .malformed
                }
            }
        }
    }

    extension HTTP.Client.Public {
        @discardableResult
        public static func admit(
            _ address: IETF.RFC.`3986`.URI
        ) throws(Error) -> IETF.RFC.`3986`.URI.Host {
            guard address.isHTTP else { throw .scheme }
            guard address.userinfo == nil else { throw .userinfo }
            guard let host = address.host else { throw .malformed }
            try admit(host)
            return host
        }

        public static func admit(_ host: IETF.RFC.`3986`.URI.Host) throws(Error) {
            switch host {
            case .ipv4(let address): try admit(.v4(address))
            case .ipv6(let scoped): try admit(.v6(scoped.address))

            case .registeredName(let name):
                guard let reserved = IETF.RFC.`6761`.name(containing: name) else { return }
                guard reserved.resolution == .ordinary else { throw .reserved(reserved) }
            }
        }

        public static func admit(_ address: IP.Address) throws(Error) {
            let reachable =
                switch address {
                case .v4(let v4): IETF.RFC.`6890`.IPv4.isGloballyReachable(v4)
                case .v6(let v6): IETF.RFC.`6890`.IPv6.isGloballyReachable(v6)
                }
            guard reachable else { throw .restricted(address) }
        }
    }

    extension HTTP.Client.Public {

        static let credentials: [IETF.RFC.`9110`.Field.Name] = [
            .authorization,
            .init(unchecked: "Cookie"),
            .init(unchecked: "Proxy-Authorization"),
        ]

        static let redirections: Set<IETF.RFC.`9110`.Status> = [
            .movedPermanently, .found, .seeOther, .temporaryRedirect, .permanentRedirect,
        ]

        func destination(of address: IETF.RFC.`3986`.URI) async throws(Error) -> IP.Address {
            let host = try Self.admit(address)
            let candidates = try await addresses(of: host)
            for candidate in candidates { try Self.admit(candidate) }
            guard let first = candidates.first else { throw .unresolved }
            return first
        }

        func addresses(of host: IETF.RFC.`3986`.URI.Host) async throws(Error) -> [IP.Address] {
            let addresses = try await resolve(host)
            guard !addresses.isEmpty else { throw .unresolved }
            return addresses
        }

        func accepted(
            _ response: IETF.RFC.`9110`.Message.Response<[Byte]>
        ) throws(Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            guard let field = response.headers[.contentType].first else { throw .media }
            let type: IETF.RFC.`9110`.MediaType
            do { type = try IETF.RFC.`9110`.MediaType(field.text) } catch { throw .media }
            guard media.contains(where: { $0.type == type.type && $0.subtype == type.subtype }) else { throw .media }
            var response = response
            response.content = response.content.map { Array($0.prefix(size)) }
            return response
        }
    }
#endif
