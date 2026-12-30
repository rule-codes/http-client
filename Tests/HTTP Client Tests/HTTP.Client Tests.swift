import Byte
import HTTP
import HTTP_Client
import HTTP_Client_Fetch
import IETF_RFC_3986
import IETF_RFC_6750
import IETF_RFC_9110
import Testing

extension HTTP.Client {
    @Suite struct Local {}
}

extension HTTP.Client.Local {
    @Suite struct Unit {
        @Test(.timeLimit(.minutes(1))) func `an in-process client hands the request to the answer and returns its response`() async throws {
            let client = HTTP.Client.answered { request in
                IETF.RFC.`9110`.Message.Response(status: 200, content: request.content.map { Array($0.reversed()) })
            }
            let response = try await client.send(
                IETF.RFC.`9110`.Message.Request(
                    method: .post,
                    target: IETF.RFC.`9110`.Target(unchecked: "/echo"),
                    content: Array("abc".utf8).map { Byte(bitPattern: $0) }
                )
            )
            #expect(response.status.code == 200)
            #expect(response.content.map { String(decoding: $0.map { $0.bitPattern }, as: UTF8.self) } == "cba")
        }
    }
}

extension HTTP.Client {
    @Suite struct Bodies {
        @Test(.timeLimit(.minutes(1))) func `a body of chunks, and a body wrapping it, give the chunks in order`() async throws {
            let chunks = ["ab", "c"].map { $0.utf8.map { Byte(bitPattern: $0) } }
            var given: [[Byte]] = []
            for try await chunk in HTTP.Client.Body(HTTP.Client.Body(chunks: chunks)) {
                given.append(chunk)
            }

            #expect(given == chunks)
        }
    }
}

extension HTTP.Client {
    @Suite struct Reaching {
        static var echo: HTTP.Client {
            .answered { request in
                IETF.RFC.`9110`.Message.Response(
                    status: 200,
                    content: ((request.headers[.authorization].first?.description ?? "none") + " " + (request.target.reference ?? ""))
                        .utf8.map { Byte(bitPattern: $0) }
                )
            }
        }

        static func sent(by client: HTTP.Client, to address: String) async throws -> String {
            let target = IETF.RFC.`3986`.URI(unchecked: address)
            let response = try await client.reaching(target).send(IETF.RFC.`9110`.Message.Request(method: .get, target: .resource(target)))
            return String(decoding: (response.content ?? []).map(\.bitPattern), as: UTF8.self)
        }

        static func keyed(_ client: HTTP.Client) -> HTTP.Client {
            client.authorized(wrapping: { inner in
                HTTP.Client { request throws(HTTP.Client.Error) in
                    var request = request
                    request.headers.append(.init(name: .authorization, value: .init(unchecked: "Bearer secret")))
                    return try await inner.send(request)
                }
            })
        }

        @Test(.timeLimit(.minutes(1))) func `the key goes to the client's own origin and to no other host`() async throws {
            let key = try IETF.RFC.`6750`.Bearer(token: "secret")
            let origin = IETF.RFC.`3986`.URI(unchecked: "https://api.shop.example")
            let other = IETF.RFC.`3986`.URI(unchecked: "https://files.shop.example")
            let counter = HTTP.Client.Counter()
            let clients = [
                try Self.echo.origin(origin, and: [other]).bearer(key),
                try Self.echo.bearer(key).origin(origin, and: [other]),
                counter.counting(try Self.echo.origin(origin, and: [other]).bearer(key)),
                counter.counting(Self.echo.origin(origin, and: [other])).header(.init(name: .authorization, value: try .init("Bearer secret"))),
                Self.echo.origin(origin, and: [other]).prepared(knowing: { request, _ in
                    var request = request
                    request.headers.append(.init(name: .authorization, value: .init(unchecked: "Bearer secret")))
                    return request
                }),
                Self.keyed(Self.echo.origin(origin, and: [other])),
                Self.keyed(Self.echo).origin(origin, and: [other]),
                Self.keyed(counter.counting(Self.echo)).origin(origin, and: [other]),
            ]
            for client in clients {
                #expect(try await Self.sent(by: client, to: "https://api.shop.example/next") == "Bearer secret https://api.shop.example/next")
                #expect(try await Self.sent(by: client, to: "https://files.shop.example/a") == "Bearer secret https://files.shop.example/a")
                for elsewhere in ["https://stream.elsewhere.example/a?s=1", "http://api.shop.example/a", "https://api.shop.example:8443/a"] {
                    #expect(try await Self.sent(by: client, to: elsewhere) == "none " + elsewhere)
                }
            }
        }

        @Test(.timeLimit(.minutes(1))) func `a client that nothing prepared reaches every address`() async throws {
            #expect(try await Self.sent(by: Self.echo, to: "https://elsewhere.example/a") == "none https://elsewhere.example/a")
        }

        @Test(.timeLimit(.minutes(1)), arguments: [("https://api.shop.example", IETF.RFC.`9110`.Target.asterisk), ("api.shop.example", IETF.RFC.`9110`.Target(unchecked: "/a"))])
        func `a target that is no path, and an origin that is no address, are refused`(origin: String, target: IETF.RFC.`9110`.Target) async throws {
            let client = Self.echo.origin(IETF.RFC.`3986`.URI(unchecked: origin))
            await #expect(throws: HTTP.Client.Error.malformed) {
                _ = try await client.send(IETF.RFC.`9110`.Message.Request(method: .get, target: target))
            }
        }

        @Test(.timeLimit(.minutes(1))) func `an address of another host that no call was given is still refused`() async throws {
            let client = Self.echo.origin(IETF.RFC.`3986`.URI(unchecked: "https://api.shop.example"))
            await #expect(throws: HTTP.Client.Error.self) {
                _ = try await client.send(
                    IETF.RFC.`9110`.Message.Request(method: .get, target: .resource(IETF.RFC.`3986`.URI(unchecked: "https://elsewhere.example/a")))
                )
            }
        }
    }
}
