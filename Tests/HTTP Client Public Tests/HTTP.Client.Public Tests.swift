#if Public
    import Byte
    import Domain_Name_System
    import HTTP
    import HTTP_Client
    import HTTP_Client_Public
    import IP_Address
    import IETF_RFC_1035
    import IETF_RFC_3986
    import IETF_RFC_9110
    import Testing

    extension HTTP.Client.Public {
        @Suite struct Unit {}
    }

    extension HTTP.Client.Public.Unit {
        struct Stub: DNS.Resolver.`Protocol` {
            struct Unknown: Swift.Error {}

            let table: [String: [IP.Address]]

            func resolve(_ query: DNS.Query) async throws(Unknown) -> [IP.Address] {
                guard let addresses = table[query.name.name.lowercased()] else { throw Unknown() }
                return addresses
            }
        }

        static let resolver = Stub(table: [
            "example.com": [Self.v4(93, 184, 215, 14)],
            "www.example.com": [
                Self.v4(93, 184, 215, 15), .v6(IETF.RFC.`4291`.IPv6.Address(0x2606, 0x2800, 0x21f, 0xcb07, 0, 0, 0, 0x6820)),
            ],
            "intranet.example.com": [Self.v4(10, 0, 0, 7)],
            "mixed.example.com": [
                Self.v4(93, 184, 215, 16), .v6(IETF.RFC.`4291`.IPv6.Address(0xfe80, 0, 0, 0, 0, 0, 0, 1)),
            ],
        ])

        static func v4(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> IP.Address {
            .v4(IETF.RFC.`791`.IPv4.Address(Byte(bitPattern: a), Byte(bitPattern: b), Byte(bitPattern: c), Byte(bitPattern: d)))
        }

        static func bytes(_ text: String) -> [Byte] { Array(text.utf8).map { Byte(bitPattern: $0) } }

        static func page(
            _ body: String,
            type: String = "text/html; charset=utf-8"
        )
            -> IETF.RFC.`9110`.Message.Response<[Byte]>
        {
            IETF.RFC.`9110`.Message.Response(
                status: .ok,
                headers: [IETF.RFC.`9110`.Field(name: .contentType, value: .init(unchecked: type))],
                content: bytes(body)
            )
        }

        static func redirect(to location: String) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            IETF.RFC.`9110`.Message.Response(
                status: .found,
                headers: [IETF.RFC.`9110`.Field(name: .location, value: .init(unchecked: location))]
            )
        }

        static let site = HTTP.Client.answered { request in
            guard let path = request.target.path?.description else {
                return IETF.RFC.`9110`.Message.Response(status: .badRequest)
            }
            if path.hasPrefix("/hop/"), let n = Int(path.dropFirst(5)) {
                return n == 0 ? page("arrived") : redirect(to: "/hop/\(n - 1)")
            }
            switch path {
            case "/": return page("home")
            case "/private": return redirect(to: "http://intranet.example.com/")
            case "/loopback": return redirect(to: "http://127.0.0.1/")
            case "/userinfo": return redirect(to: "http://user:secret@example.com/")
            case "/json": return page("{}", type: "application/json")
            case "/untyped": return IETF.RFC.`9110`.Message.Response(status: .ok, content: bytes("x"))
            case "/large": return page(String(repeating: "a", count: 100))
            default: return IETF.RFC.`9110`.Message.Response(status: .notFound)
            }
        }

        static func client(redirects: Cardinal = 4, size: Index<Byte>.Count = 64) -> HTTP.Client.Public {
            HTTP.Client.Public(
                client: site,
                resolver: resolver,
                redirects: redirects,
                size: size,
                media: [.html]
            )
        }

        static func uri(_ text: String) throws(IETF.RFC.`3986`.Error) -> IETF.RFC.`3986`.URI {
            try IETF.RFC.`3986`.URI(text)
        }

        @Test func `a public page is fetched`() async throws {
            let response = try await Self.client().get(Self.uri("https://www.example.com/"))
            #expect(response.status == .ok)
            #expect(response.content == Self.bytes("home"))
        }

        @Test func `a redirect chain at the limit is followed`() async throws {
            let response = try await Self.client(redirects: 4).get(Self.uri("http://example.com/hop/4"))
            #expect(response.content == Self.bytes("arrived"))
        }

        @Test func `a redirect chain over the limit is refused`() async {
            await #expect(throws: HTTP.Client.Public.Error.redirects) {
                try await Self.client(redirects: 4).get(Self.uri("http://example.com/hop/5"))
            }
            await #expect(throws: HTTP.Client.Public.Error.redirects) {
                try await Self.client(redirects: 0).get(Self.uri("http://example.com/hop/1"))
            }
        }

        @Test func `an address is admitted by itself, without a request`() async throws {
            try await Self.client().admit(Self.uri("https://www.example.com/hook"))
            await #expect(throws: HTTP.Client.Public.Error.restricted(Self.v4(10, 0, 0, 7))) {
                try await Self.client().admit(Self.uri("https://intranet.example.com/hook"))
            }
            await #expect(throws: HTTP.Client.Public.Error.scheme) {
                try await Self.client().admit(Self.uri("ftp://example.com/"))
            }
        }

        @Test func `a redirect to a private address is refused`() async {
            await #expect(throws: HTTP.Client.Public.Error.restricted(Self.v4(10, 0, 0, 7))) {
                try await Self.client().get(Self.uri("http://example.com/private"))
            }
            await #expect(throws: HTTP.Client.Public.Error.restricted(Self.v4(127, 0, 0, 1))) {
                try await Self.client().get(Self.uri("http://example.com/loopback"))
            }
        }

        @Test func `a host with any link-local address is refused`() async {
            await #expect(
                throws: HTTP.Client.Public.Error.restricted(.v6(IETF.RFC.`4291`.IPv6.Address(0xfe80, 0, 0, 0, 0, 0, 0, 1)))
            ) {
                try await Self.client().get(Self.uri("http://mixed.example.com/"))
            }
            await #expect(
                throws: HTTP.Client.Public.Error.restricted(.v6(IETF.RFC.`4291`.IPv6.Address(0, 0, 0, 0, 0, 0, 0, 1)))
            ) {
                try await Self.client().get(Self.uri("http://[::1]/"))
            }
        }

        @Test func `user information is refused, at the start and after a redirect`() async {
            await #expect(throws: HTTP.Client.Public.Error.userinfo) {
                try await Self.client().get(Self.uri("http://user@example.com/"))
            }
            await #expect(throws: HTTP.Client.Public.Error.userinfo) {
                try await Self.client().get(Self.uri("http://example.com/userinfo"))
            }
        }

        @Test func `a scheme other than http or https is refused`() async {
            await #expect(throws: HTTP.Client.Public.Error.scheme) {
                try await Self.client().get(Self.uri("ftp://example.com/"))
            }
        }

        @Test func `a host the resolver cannot answer is refused`() async {
            await #expect(throws: HTTP.Client.Public.Error.unresolved) {
                try await Self.client().get(Self.uri("http://unknown.example.com/"))
            }
        }

        @Test func `a wrong or missing content type is refused`() async {
            await #expect(throws: HTTP.Client.Public.Error.media) {
                try await Self.client().get(Self.uri("http://example.com/json"))
            }
            await #expect(throws: HTTP.Client.Public.Error.media) {
                try await Self.client().get(Self.uri("http://example.com/untyped"))
            }
        }

        @Test func `an oversized body is cut off at the limit`() async throws {
            let response = try await Self.client(size: 64).get(Self.uri("http://example.com/large"))
            #expect(response.content == Self.bytes(String(repeating: "a", count: 64)))
        }
    }
#endif
