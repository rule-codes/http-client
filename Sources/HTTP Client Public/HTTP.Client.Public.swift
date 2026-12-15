#if Public
    public import Byte
    public import Domain_Name_System
    public import HTTP
    public import HTTP_Client
    public import IP_Address
    import IETF_RFC_1035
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
            let resolve: @Sendable (DNS.Query) async -> [IP.Address]?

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
                self.resolve = { query in
                    do throws(Resolver.Failure) {
                        return try await resolver.resolve(query)
                    } catch {
                        return nil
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
            let checked = try await admit(address)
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

        static let credentials: [IETF.RFC.`9110`.Field.Name] = [
            .authorization,
            .init(unchecked: "Cookie"),
            .init(unchecked: "Proxy-Authorization"),
        ]

        static let redirections: Set<IETF.RFC.`9110`.Status> = [
            .movedPermanently, .found, .seeOther, .temporaryRedirect, .permanentRedirect,
        ]

        func admit(_ address: IETF.RFC.`3986`.URI) async throws(Error) -> IP.Address {
            guard address.isHTTP else { throw .scheme }
            guard address.userinfo == nil else { throw .userinfo }
            guard let host = address.host else { throw .malformed }
            let candidates = try await addresses(of: host)
            for candidate in candidates where !Self.isGloballyReachable(candidate) {
                throw .restricted(candidate)
            }
            guard let first = candidates.first else { throw .unresolved }
            return first
        }

        func addresses(of host: IETF.RFC.`3986`.URI.Host) async throws(Error) -> [IP.Address] {
            if let v4 = host.ipv4Address { return [.v4(v4)] }
            if let v6 = host.ipv6Address { return [.v6(v6)] }
            guard let name = host.registeredNameValue else { throw .malformed }
            let domain: IETF.RFC.`1035`.Domain
            do throws(IETF.RFC.`1035`.Domain.Error) {
                domain = try IETF.RFC.`1035`.Domain(name)
            } catch {
                throw .malformed
            }
            guard let addresses = await resolve(DNS.Query(name: domain)), !addresses.isEmpty else {
                throw .unresolved
            }
            return addresses
        }

        static func isGloballyReachable(_ address: IP.Address) -> Bool {
            switch address {
            case .v4(let v4): IETF.RFC.`6890`.IPv4.isGloballyReachable(v4)
            case .v6(let v6): IETF.RFC.`6890`.IPv6.isGloballyReachable(v6)
            }
        }

        func accepted(
            _ response: IETF.RFC.`9110`.Message.Response<[Byte]>
        ) throws(Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            guard let field = response.headers[.contentType].first,
                let type = IETF.RFC.`9110`.MediaType(parsing: field.description),
                media.contains(where: { admitted in
                    admitted.type.lowercased() == type.type.lowercased()
                        && admitted.subtype.lowercased() == type.subtype.lowercased()
                })
            else { throw .media }
            var response = response
            response.content = response.content.map { Array($0.prefix(size)) }
            return response
        }
    }
#endif
