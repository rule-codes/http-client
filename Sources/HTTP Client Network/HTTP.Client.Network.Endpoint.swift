#if Socket && !AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Domain_Name_System
    import Domain_Name_System_ISO_9945
    import HTTP
    import HTTP_Client
    import IETF_RFC_1035
    import IETF_RFC_3986
    import IETF_RFC_9110
    import IP_Address
    import TLS

    extension HTTP.Client.Network {
        struct Endpoint: Sendable {
            let host: IETF.RFC.`3986`.URI.Host

            // swift-linter:disable:next raw concept
            // REASON: the TCP port handed straight to Socket.TCP.Connection.connect(to:port:io:), which takes UInt16.
            let port: UInt16

            let secure: Bool

            let authority: String

            let pinned: IP.Address?
        }
    }

    extension HTTP.Client.Network.Endpoint {
        init(_ target: IETF.RFC.`9110`.Target, at pinned: IP.Address? = nil) throws(HTTP.Client.Error) {
            guard case .resource(let address) = target,
                let scheme = address.scheme,
                scheme.isHTTP,
                let host = address.host,
                let base = address.base
            else { throw .malformed }
            self.host = host
            self.secure = scheme.isSecure
            self.port = address.port?.value ?? (scheme.isSecure ? 443 : 80)
            self.authority = String(base.value.dropFirst(scheme.value.count + 3))
            self.pinned = pinned
        }

        func addresses() async throws(HTTP.Client.Error) -> [IP.Address] {
            if let pinned { return [pinned] }
            switch host {
            case .ipv4(let address):
                return [.v4(address)]

            case .ipv6(let address):
                return [.v6(address.address)]

            case .registeredName(let name):
                let domain: IETF.RFC.`1035`.Domain
                do throws(IETF.RFC.`1035`.Domain.Error) {
                    domain = try IETF.RFC.`1035`.Domain(name)
                } catch {
                    throw .unreachable
                }
                do throws(DNS.Resolver.System.Failure) {
                    return try await DNS.Resolver.System().resolve(DNS.Query(name: domain))
                } catch {
                    throw .unreachable
                }
            }
        }

        func reference() throws(HTTP.Client.Error) -> IETF.RFC.`9525`.Reference {
            switch host {
            case .ipv4(let address):
                return .ipv4(address)

            case .ipv6(let address):
                return .ipv6(address.address)

            case .registeredName(let name):
                do throws(IETF.RFC.`1123`.Domain.Error) {
                    return .dns(try IETF.RFC.`1123`.Domain(name))
                } catch {
                    throw .malformed
                }
            }
        }
    }
#endif
