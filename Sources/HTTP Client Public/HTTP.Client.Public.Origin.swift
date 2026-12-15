#if Public
    import Byte
    import Domain_Name_System
    import HTTP
    import HTTP_Client
    import IP_Address
    import IETF_RFC_1035
    import IETF_RFC_3986
    import IETF_RFC_6890
    import IETF_RFC_9110

    extension HTTP.Client.Public {
        struct Origin: Equatable {
            let scheme: String?
            let host: IETF.RFC.`3986`.URI.Host?

            // swift-linter:disable:next raw concept
            // REASON: the port as the URI holds it, only compared.
            let port: UInt16?

            init(_ address: IETF.RFC.`3986`.URI) {
                let scheme = address.scheme
                self.scheme = scheme.map { $0.value.lowercased() }
                self.host = address.host
                self.port = address.port?.value ?? scheme.map { $0.isSecure ? 443 : 80 }
            }
        }
    }
#endif
