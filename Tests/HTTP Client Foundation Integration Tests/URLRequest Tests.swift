import Byte
import Foundation
import HTTP
import HTTP_Client
import HTTP_Client_Foundation_Integration
import IETF_RFC_9110
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@Suite struct `URLRequest Tests` {
    static let base = URL(string: "http://stub.test")

    static func bytes(_ text: String) -> [Byte] { text.utf8.map { Byte(bitPattern: $0) } }

    static func field(_ name: String, in headers: IETF.RFC.`9110`.Message.Headers) -> String? {
        headers.first { "\($0.name)".lowercased() == name.lowercased() }.map { "\($0.value)" }
    }

    static func get(_ path: String) -> IETF.RFC.`9110`.Message.Request<[Byte]> {
        IETF.RFC.`9110`.Message.Request(method: .get, target: IETF.RFC.`9110`.Target(unchecked: path))
    }

    @Test func `a request becomes a URLRequest: its target resolved, method, fields and body, Host left out`() throws {
        let request = IETF.RFC.`9110`.Message.Request<[Byte]>(
            method: .post,
            target: IETF.RFC.`9110`.Target(unchecked: "/asked?q=1"),
            headers: [
                IETF.RFC.`9110`.Field(name: .host, value: .init(unchecked: "rule.law")),
                IETF.RFC.`9110`.Field(name: .init(unchecked: "X-Asked"), value: .init(unchecked: "yes")),
            ],
            content: Self.bytes("hello")
        )
        let sent = try URLRequest(request, relativeTo: Self.base)
        #expect(sent.url?.absoluteString == "http://stub.test/asked?q=1")
        #expect(sent.httpMethod == "POST")
        #expect(sent.value(forHTTPHeaderField: "X-Asked") == "yes")
        #expect(sent.value(forHTTPHeaderField: "Host") == nil)
        #expect(sent.httpBody == Data("hello".utf8))
    }

    @Test func `a relative target with no base is malformed`() {
        #expect(throws: HTTP.Client.Error.malformed) {
            _ = try URLRequest(Self.get("/asked"), relativeTo: nil)
        }
    }

    @Test func `an HTTP response becomes a response with its status, fields and the content given`() throws {
        let url = try #require(Self.base)
        let answered = try #require(
            HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["X-Answer": "gone"])
        )
        let response = try IETF.RFC.`9110`.Message.Response(answered, content: Self.bytes("body"))
        #expect(response.status.code == 404)
        #expect(Self.field("X-Answer", in: response.headers) == "gone")
        #expect(response.content == Self.bytes("body"))
    }

    @Test func `a response that is not HTTP is malformed`() throws {
        let url = try #require(Self.base)
        let answered = URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        #expect(throws: HTTP.Client.Error.malformed) {
            _ = try IETF.RFC.`9110`.Message.Response(answered, content: Self.bytes(""))
        }
    }
}
