#if Public
    import Byte
    import Domain_Name_System
    import HTTP
    import HTTP_Client
    import IP_Address
    import IETF_RFC_1035
    import IANA_Media_Types
    import IETF_RFC_3986
    import IETF_RFC_6761
    import IETF_RFC_9110
    import Standard_Library_Extensions_Test_Support
    import Testing

    @testable import HTTP_Client_Public

    extension HTTP.Client.Public {
        @Suite(.hang) struct Unit {}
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
            "rule.codes": [Self.v4(93, 184, 215, 17)],
            "nowhere.example.com": [],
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
            case "/unnamed": return page("x", type: "nonsense")
            case "/lost": return IETF.RFC.`9110`.Message.Response(status: .found)
            case "/astray": return redirect(to: "http://[")
            case "/large": return page(String(repeating: "a", count: 100))
            default: return IETF.RFC.`9110`.Message.Response(status: .notFound)
            }
        }

        static func client(redirects: Cardinal = 4, size: Index<Byte>.Count = 64) -> HTTP.Client.Public {
            HTTP.Client.Public(
                connect: { _ in site },
                resolver: resolver,
                redirects: redirects,
                size: size,
                media: [.html]
            )
        }

        static func request(_ text: String) throws(IETF.RFC.`3986`.Error) -> IETF.RFC.`9110`.Message.Request<[Byte]> {
            IETF.RFC.`9110`.Message.Request(method: .get, target: .resource(try uri(text)))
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

        @Test func `a request is checked and sent in one step, and its answer comes back as it is`() async throws {
            let missing = try await Self.client().send(Self.request("https://www.example.com/hook"))
            #expect(missing.status == .notFound)
            let moved = try await Self.client().send(Self.request("http://example.com/private"))
            #expect(moved.status == .found)
            await #expect(throws: HTTP.Client.Public.Error.restricted(Self.v4(10, 0, 0, 7))) {
                try await Self.client().send(Self.request("https://intranet.example.com/hook"))
            }
            await #expect(throws: HTTP.Client.Public.Error.scheme) {
                try await Self.client().send(Self.request("ftp://example.com/"))
            }
        }

        actor Log {
            var asked = 0
            var local: [String] = []
            var fields: [String: [String]] = [:]

            func ask() -> Int {
                asked += 1
                return asked
            }

            func reach(_ path: String) { local.append(path) }

            func keep(_ request: IETF.RFC.`9110`.Message.Request<[Byte]>) {
                let names = ["authorization", "cookie", "proxy-authorization"]
                fields[request.target.reference ?? ""] = request.headers.map { "\($0.name)".lowercased() }.filter(names.contains)
            }
        }

        struct Rebinding: DNS.Resolver.`Protocol` {
            let log: Log

            func resolve(_ query: DNS.Query) async throws(Never) -> [IP.Address] {
                await log.ask() == 1 ? [HTTP.Client.Public.Unit.v4(93, 184, 215, 14)] : [HTTP.Client.Public.Unit.v4(127, 0, 0, 1)]
            }
        }

        @Test func `a name that answers with a local address at the second question never reaches the local server`() async throws {
            let log = Log()
            let local = HTTP.Client.answered { request in
                await log.reach(request.target.path?.description ?? "")
                return Self.page("local")
            }
            let client = HTTP.Client.Public(
                connect: { address in address == Self.v4(127, 0, 0, 1) ? local : Self.site },
                resolver: Rebinding(log: log),
                redirects: 0,
                size: 64,
                media: [.html]
            )
            let response = try await client.send(Self.request("http://rebinding.example.com/"))
            #expect(response.content == Self.bytes("home"))
            #expect(await log.local.isEmpty)
            #expect(await log.asked == 1)
        }

        @Test func `credentials are left out once a redirect leaves the origin, also when a later one leads back`() async throws {
            let log = Log()
            let site = HTTP.Client.answered { request in
                await log.keep(request)
                switch request.target.reference ?? "" {
                case "http://example.com/within": return Self.redirect(to: "/echo")
                case "http://example.com/away": return Self.redirect(to: "https://example.com/back")
                case "https://example.com/back": return Self.redirect(to: "http://example.com/echo")
                default: return Self.page("echo")
                }
            }
            let client = HTTP.Client.Public(
                connect: { _ in site },
                resolver: Self.resolver,
                redirects: 4,
                size: 64,
                media: [.html]
            )
            let credentials: IETF.RFC.`9110`.Message.Headers = [
                IETF.RFC.`9110`.Field(name: .authorization, value: .init(unchecked: "Bearer secret")),
                IETF.RFC.`9110`.Field(name: .init(unchecked: "Cookie"), value: .init(unchecked: "session=1")),
                IETF.RFC.`9110`.Field(name: .init(unchecked: "Proxy-Authorization"), value: .init(unchecked: "Basic x")),
            ]
            let all = ["authorization", "cookie", "proxy-authorization"]
            _ = try await client.get(Self.uri("http://example.com/within"), headers: credentials)
            #expect(await log.fields["http://example.com/echo"] == all)
            _ = try await client.get(Self.uri("http://example.com/away"), headers: credentials)
            #expect(await log.fields["http://example.com/away"] == all)
            #expect(await log.fields["https://example.com/back"] == [])
            #expect(await log.fields["http://example.com/echo"] == [])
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

        @Test func `an address of an unknown version is an unsupported mechanism`() async {
            await #expect(throws: HTTP.Client.Public.Error.unsupportedAddressMechanism(versionFlag: "1")) {
                try await Self.client().get(Self.uri("http://[v1.fe80::a+en1]/"))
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
        static func admitted(_ text: String) throws -> Bool {
            let address = try Self.uri(text)
            do throws(HTTP.Client.Public.Error) {
                try HTTP.Client.Public.admit(address)
                return true
            } catch {
                return false
            }
        }

        @Test func `a public name or a public address may be reached`() throws {
            #expect(try Self.admitted("https://www.example.com/"))
            #expect(try Self.admitted("https://93.184.215.14/"))
            #expect(try Self.admitted("https://[2606:2800:21f:cb07::6820]/"))
            #expect(try Self.admitted("https://www.example.test/"))
        }

        @Test func `a private, loopback or link-local IPv4 literal is refused`() throws {
            for (text, address) in [
                ("http://10.0.0.7/", Self.v4(10, 0, 0, 7)),
                ("http://127.0.0.1/", Self.v4(127, 0, 0, 1)),
                ("http://169.254.169.254/", Self.v4(169, 254, 169, 254)),
            ] {
                #expect(throws: HTTP.Client.Public.Error.restricted(address)) {
                    try HTTP.Client.Public.admit(Self.uri(text))
                }
            }
        }

        @Test func `a loopback, link-local or unique-local IPv6 literal is refused`() throws {
            for (text, address) in [
                ("http://[::1]/", IETF.RFC.`4291`.IPv6.Address(0, 0, 0, 0, 0, 0, 0, 1)),
                ("http://[fe80::1]/", IETF.RFC.`4291`.IPv6.Address(0xfe80, 0, 0, 0, 0, 0, 0, 1)),
                ("http://[fd00::1]/", IETF.RFC.`4291`.IPv6.Address(0xfd00, 0, 0, 0, 0, 0, 0, 1)),
            ] {
                #expect(throws: HTTP.Client.Public.Error.restricted(.v6(address))) {
                    try HTTP.Client.Public.admit(Self.uri(text))
                }
            }
        }

        @Test func `a name under localhost is refused, as RFC 6761 section 6.3 makes it loopback`() throws {
            for text in ["http://localhost/", "http://api.LOCALHOST./"] {
                #expect(throws: HTTP.Client.Public.Error.reserved(.localhost)) {
                    try HTTP.Client.Public.admit(Self.uri(text))
                }
            }
        }

        @Test func `a name under invalid is refused, as RFC 6761 section 6.4 makes it never resolve`() throws {
            #expect(throws: HTTP.Client.Public.Error.reserved(.invalid)) {
                try HTTP.Client.Public.admit(Self.uri("https://host.invalid/"))
            }
        }

        @Test func `an address with another scheme, user information or no host is refused`() throws {
            #expect(throws: HTTP.Client.Public.Error.scheme) {
                try HTTP.Client.Public.admit(Self.uri("ftp://example.com/"))
            }
            #expect(throws: HTTP.Client.Public.Error.userinfo) {
                try HTTP.Client.Public.admit(Self.uri("http://user@example.com/"))
            }
            #expect(throws: HTTP.Client.Public.Error.malformed) {
                try HTTP.Client.Public.admit(Self.uri("http:/path"))
            }
        }

        @Test func `a name under localhost is refused before it is resolved`() async {
            await #expect(throws: HTTP.Client.Public.Error.reserved(.localhost)) {
                try await Self.client().get(Self.uri("http://api.localhost/"))
            }
        }
    }

    extension HTTP.Client.Public.Unit {
        @Test(arguments: ["http:///x", "http://example.com:65536/"])
        func `an empty host and a port that Port cannot hold are not admitted`(text: String) throws {
            let address = try Self.uri(text)
            #expect(throws: HTTP.Client.Public.Error.self) { try HTTP.Client.Public.admit(address) }
        }
    }

    extension HTTP.Client.Public.Unit {
        @Test func `a name that nothing reserves is fetched`() async throws {
            #expect(try await Self.client().get(Self.uri("https://rule.codes/")).content == Self.bytes("home"))
        }

        @Test func `a name that is no domain, and one without an address, are refused`() async {
            await #expect(throws: HTTP.Client.Public.Error.malformed) {
                try await Self.client().get(Self.uri("http://" + String(repeating: "a", count: 64) + ".example.com/"))
            }
            await #expect(throws: HTTP.Client.Public.Error.unresolved) {
                try await Self.client().get(Self.uri("http://nowhere.example.com/"))
            }
        }

        @Test func `an address literal of an unknown version is not resolved`() async throws {
            let host = try #require(try Self.uri("http://[v1.fe80::a+en1]/").host)
            await #expect(throws: HTTP.Client.Public.Error.unsupportedAddressMechanism(versionFlag: "1")) {
                try await Self.client().resolve(host)
            }
        }

        @Test func `a request that names no address is malformed`() async {
            await #expect(throws: HTTP.Client.Public.Error.malformed) {
                try await Self.client().send(.init(method: .get, target: IETF.RFC.`9110`.Target(unchecked: "/path")))
            }
        }

        @Test func `a failure of the client beneath is told, for one request and for a page`() async {
            let client = HTTP.Client.Public(
                connect: { _ in HTTP.Client { _ throws(HTTP.Client.Error) in throw .interrupted } },
                resolver: Self.resolver,
                redirects: 4,
                size: 64,
                media: [.html]
            )
            await #expect(throws: HTTP.Client.Public.Error.client(.interrupted)) { try await client.send(Self.request("http://example.com/")) }
            await #expect(throws: HTTP.Client.Public.Error.client(.interrupted)) { try await client.get(Self.uri("http://example.com/")) }
            #expect(HTTP.Client.Public.Error(HTTP.Client.Redirect.Error.client(.interrupted)) == .client(.interrupted))
        }

        @Test(arguments: ["http://example.com/lost", "http://example.com/astray"])
        func `a redirect that leads nowhere is malformed`(address: String) async {
            await #expect(throws: HTTP.Client.Public.Error.malformed) { try await Self.client().get(Self.uri(address)) }
        }

        @Test func `a content type that cannot be read is refused`() async {
            await #expect(throws: HTTP.Client.Public.Error.media) { try await Self.client().get(Self.uri("http://example.com/unnamed")) }
        }
    }
#endif
