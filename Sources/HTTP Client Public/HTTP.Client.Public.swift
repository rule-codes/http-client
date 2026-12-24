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
                    do throws(Either<DNS.Resolver.Host.Error, Resolver.Failure>) {
                        return try await resolver.addresses(of: host)
                    } catch {
                        switch error {
                        case .left(.domain): throw .malformed

                        case .left(.unsupportedAddressMechanism(let versionFlag)):
                            throw .unsupportedAddressMechanism(versionFlag: versionFlag)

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
            let redirect = HTTP.Client.Redirect(limit: redirects, crossOrigin: true, insecure: true)
            let answer = try await redirect.follow(
                IETF.RFC.`9110`.Message.Request<[Byte]>(method: .get, target: .resource(address), headers: headers),
                sending: { request throws(Error) in try await send(request) },
                refusing: { refusal in
                    switch refusal {
                    case .relative, .location: .malformed
                    case .insecure, .origin, .circle, .limit: .redirects
                    case .client(let error): .client(error)
                    }
                }
            )
            guard !HTTP.Client.Redirect.statuses.contains(answer.response.status) else { throw .malformed }
            return try accepted(answer.response)
        }
    }

    extension HTTP.Client.Public {
        @discardableResult
        public static func admit(
            _ address: IETF.RFC.`3986`.URI
        ) throws(Error) -> IETF.RFC.`3986`.URI.Host {
            guard address.isHTTP else { throw .scheme }
            guard address.userinfo == nil else { throw .userinfo }
            guard let host = address.host, address.unheldPort == nil else { throw .malformed }
            try admit(host)
            return host
        }

        public static func admit(_ host: IETF.RFC.`3986`.URI.Host) throws(Error) {
            switch host {
            case .ipv4(let address): try admit(.v4(address))
            case .ipv6(let address): try admit(.v6(address))

            case .ipvFuture(let literal):
                throw .unsupportedAddressMechanism(versionFlag: literal.versionFlag)

            case .registeredName(let name):
                guard !name.isEmpty else { throw .malformed }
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
