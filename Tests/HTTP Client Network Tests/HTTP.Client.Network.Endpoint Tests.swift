#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_3986
    import IETF_RFC_9110
    import TLS
    import Testing

    @testable import HTTP_Client_Network

    private typealias Network = HTTP.Client.HTTP_Client_Network::Network

    @Suite struct `HTTP.Client.Network.Endpoint Tests` {
        private static func endpoint(_ address: Swift.String) throws(HTTP.Client.Error) -> Network.Endpoint {
            try Network.Endpoint(IETF.RFC.`9110`.Target(unchecked: address))
        }

        static func text(_ bytes: [Byte]) -> Swift.String { Swift.String(decoding: bytes.map(\.bitPattern), as: UTF8.self) }

        static func bytes(_ text: Swift.String) -> [Byte] { text.utf8.map { Byte(bitPattern: $0) } }

        static func field(_ name: Swift.String, _ value: Swift.String) -> IETF.RFC.`9110`.Field {
            IETF.RFC.`9110`.Field(name: .init(unchecked: name), value: .init(unchecked: value))
        }

        static func post(
            headers: IETF.RFC.`9110`.Message.Headers = [],
            trailers: IETF.RFC.`9110`.Message.Trailers = []
        ) -> IETF.RFC.`9110`.Message.Request<[Byte]> {
            IETF.RFC.`9110`.Message.Request(
                method: .post,
                target: IETF.RFC.`9110`.Target(unchecked: "http://a.example/x"),
                headers: headers,
                content: bytes("abc"),
                trailers: trailers
            )
        }

        @Test(arguments: [("http://a.example", 80, false), ("https://a.example", 443, true), ("https://a.example:8443", 8443, true)])
        func `an address without a port has the port of its scheme`(address: Swift.String, port: UInt16, secure: Bool) throws {
            let endpoint = try Self.endpoint(address)
            #expect(endpoint.port.value == port)
            #expect(endpoint.secure == secure)
        }

        @Test func `a server is known by its address or by its domain name`() throws {
            guard case .ipv4 = try Self.endpoint("https://127.0.0.1/").reference() else { return #expect(Bool(false), "no IPv4 reference") }
            guard case .ipv6 = try Self.endpoint("https://[::1]/").reference() else { return #expect(Bool(false), "no IPv6 reference") }
            guard case .dns(let name) = try Self.endpoint("https://a.example/").reference() else { return #expect(Bool(false), "no DNS reference") }
            #expect("\(name)" == "a.example")
            #expect(throws: HTTP.Client.Error.unsupportedAddressMechanism(versionFlag: "1")) {
                _ = try Self.endpoint("https://[v1.fe80::a+en1]/").reference()
            }
            #expect(throws: HTTP.Client.Error.malformed) { _ = try Self.endpoint("https://a_b.example/").reference() }
        }

        @Test func `a name that is no domain is unreachable`() async throws {
            let endpoint = try Self.endpoint("http://" + Swift.String(repeating: "a", count: 64) + ".example/")
            await #expect(throws: HTTP.Client.Error.unreachable) { _ = try await endpoint.addresses() }
        }

        @Test func `a request without a path asks for the root, and keeps its query`() throws {
            let request = IETF.RFC.`9110`.Message.Request<[Byte]>(method: .get, target: IETF.RFC.`9110`.Target(unchecked: "http://a.example?q=1"))
            #expect(Self.text(try Network.outgoing(request, to: Self.endpoint("http://a.example?q=1"))).hasPrefix("GET /?q=1 HTTP/1.1\r\n"))
        }

        @Test func `a whole request with trailer fields is sent as one chunk with the fields after it`() throws {
            let endpoint = try Self.endpoint("http://a.example/x")
            for headers: IETF.RFC.`9110`.Message.Headers in [[], [Self.field("Transfer-Encoding", "chunked")]] {
                let sent = Self.text(try Network.outgoing(Self.post(headers: headers, trailers: [Self.field("X-Sum", "7")]), to: endpoint))
                #expect(sent.hasSuffix("\r\n\r\n3\r\nabc\r\n0\r\nX-Sum: 7\r\n\r\n"))
                #expect(sent.lowercased().split(separator: "transfer-encoding: chunked").count == 2)
            }
        }

        @Test func `a whole request states its length once, unless its framing is given`() throws {
            let endpoint = try Self.endpoint("http://a.example/x")
            #expect(Self.text(try Network.outgoing(Self.post(), to: endpoint)).lowercased().contains("\r\ncontent-length: 3\r\n"))
            let stated = Self.text(try Network.outgoing(Self.post(headers: [Self.field("Content-Length", "3")]), to: endpoint)).lowercased()
            #expect(stated.split(separator: "content-length:").count == 2)
            let chunked = Self.text(try Network.outgoing(Self.post(headers: [Self.field("Transfer-Encoding", "chunked")]), to: endpoint)).lowercased()
            #expect(!chunked.contains("content-length:"))
        }

        @Test func `a Host field that the request has is kept`() throws {
            let sent = Self.text(try Network.outgoing(Self.post(headers: [Self.field("Host", "b.example")]), to: Self.endpoint("http://a.example/x")))
            #expect(sent.contains("b.example"))
            #expect(!sent.contains("a.example"))
        }

        @Test(arguments: [
            ([field("Content-Length", "3")], [field("X-Sum", "7")]),
            ([], [field("Content-Length", "3")]),
            ([], [field("X-Sum", "7\r\nX-Other: 8")]),
            ([field("X-Asked", "yes\r\nX-Other: no")], []),
        ])
        func `a request whose framing or fields would mislead the server is malformed`(
            headers: [IETF.RFC.`9110`.Field],
            trailers: [IETF.RFC.`9110`.Field]
        ) throws {
            let endpoint = try Self.endpoint("http://a.example/x")
            let request = Self.post(headers: IETF.RFC.`9110`.Message.Headers(headers), trailers: IETF.RFC.`9110`.Message.Trailers(trailers))
            #expect(throws: HTTP.Client.Error.malformed) { _ = try Network.outgoing(request, to: endpoint) }
        }

        @Test(arguments: [
            ([field("Content-Length", "many")], []),
            ([field("Content-Length", "-1")], []),
            ([field("Content-Length", "3"), field("Transfer-Encoding", "chunked")], []),
            ([field("Content-Length", "3")], [field("X-Sum", "7")]),
        ])
        func `an upload whose stated length cannot hold is malformed`(headers: [IETF.RFC.`9110`.Field], trailers: [IETF.RFC.`9110`.Field]) throws {
            let endpoint = try Self.endpoint("http://a.example/x")
            let body = HTTP.Client.Body(chunks: [Self.bytes("abc")])
            let request = IETF.RFC.`9110`.Message.Request(
                method: .post,
                target: IETF.RFC.`9110`.Target(unchecked: "http://a.example/x"),
                headers: IETF.RFC.`9110`.Message.Headers(headers),
                content: body,
                trailers: IETF.RFC.`9110`.Message.Trailers(trailers)
            )
            #expect(throws: HTTP.Client.Error.malformed) { _ = try Network.outgoing(uploading: request, body, to: endpoint) }
        }

        @Test func `an upload may state a length of zero, and its own transfer coding is not repeated`() throws {
            let endpoint = try Self.endpoint("http://a.example/x")
            let body = HTTP.Client.Body(chunks: [])
            func sent(_ field: IETF.RFC.`9110`.Field) throws -> (head: [Byte], upload: Network.Upload) {
                let request = IETF.RFC.`9110`.Message.Request(
                    method: .post,
                    target: IETF.RFC.`9110`.Target(unchecked: "http://a.example/x"),
                    headers: [field],
                    content: body
                )
                return try Network.outgoing(uploading: request, body, to: endpoint)
            }
            #expect(try sent(Self.field("Content-Length", "0")).upload.length == 0)
            let chunked = try sent(Self.field("Transfer-Encoding", "chunked"))
            #expect(chunked.upload.length == nil)
            #expect(Self.text(chunked.head).lowercased().split(separator: "transfer-encoding: chunked").count == 2)
        }

        @Test func `a platform whose certificates are missing or unreadable trusts no one`() throws {
            struct Unreadable: Swift.Error {}
            #expect(Network.trust { nil }.anchors.isEmpty)
            #expect(Network.trust { throw Unreadable() }.anchors.isEmpty)
        }
    }
#endif
