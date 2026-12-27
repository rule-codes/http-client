#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Domain_Name_System
    import Domain_Name_System_IETF_RFC_3986
    import Domain_Name_System_ISO_9945
    import Either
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

            let port: IETF.RFC.`3986`.URI.Port

            let secure: Bool

            let authority: String

            let path: IETF.RFC.`3986`.URI.Path

            let query: IETF.RFC.`3986`.URI.Query?

            let pinned: IP.Address?
        }
    }

    extension HTTP.Client.Network.Endpoint {
        init(_ target: IETF.RFC.`9110`.Target, at pinned: IP.Address? = nil) throws(HTTP.Client.Error) {
            guard case .resource(let address) = target,
                let scheme = address.scheme,
                scheme.isHTTP,
                let host = address.host,
                host != .registeredName(""),
                address.unheldPort == nil,
                let base = address.base
            else { throw .malformed }
            self.host = host
            self.secure = scheme.isSecure
            self.port = address.port ?? IETF.RFC.`3986`.URI.Port(scheme.isSecure ? 443 : 80)
            self.authority = String(base.value.dropFirst(scheme.value.count + 3))
            self.path = address.path.isEmpty ? [] : address.path
            self.query = address.query
            self.pinned = pinned
        }

        func addresses() async throws(HTTP.Client.Error) -> [IP.Address] {
            if let pinned { return [pinned] }
            do throws(Either<DNS.Resolver.Host.Error, DNS.Resolver.System.Failure>) {
                return try await DNS.Resolver.System().addresses(of: host)
            } catch {
                switch error {
                case .left(.unsupportedAddressMechanism(let versionFlag)):
                    throw .unsupportedAddressMechanism(versionFlag: versionFlag)

                case .left(.domain), .right: throw .unreachable
                }
            }
        }

        func reference() throws(HTTP.Client.Error) -> IETF.RFC.`9525`.Reference {
            switch host {
            case .ipv4(let address):
                return .ipv4(address)

            case .ipv6(let address):
                return .ipv6(address)

            case .ipvFuture(let literal):
                throw .unsupportedAddressMechanism(versionFlag: literal.versionFlag)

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
