#if Socket && os(Linux)
    import Byte
    import Clock_Concurrency
    import Foundation
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    import TLS
    import Standard_Library_Extensions_Test_Support
    import Testing

    @testable import HTTP_Client_Network

    private typealias Network = HTTP.Client.HTTP_Client_Network::Network

    @Suite(.hang) struct `HTTP.Client.Network.Secure Tests` {
        struct Unavailable: Swift.Error {}

        static func openssl(_ arguments: [Swift.String], in folder: URL) throws -> (process: Foundation.Process, output: Pipe, ended: AsyncStream<Int32>) {
            let process = Foundation.Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["openssl"] + arguments
            process.currentDirectoryURL = folder
            let output = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            let (ended, end) = AsyncStream<Int32>.makeStream()
            process.terminationHandler = { process in
                end.yield(process.terminationStatus)
                end.finish()
            }
            try process.run()
            return (process, output, ended)
        }

        static func certify(_ name: Swift.String, _ arguments: [Swift.String], in folder: URL) async throws {
            let (_, _, ended) = try openssl(
                ["req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256", "-nodes", "-days", "2", "-subj", "/CN=\(name)"]
                    + ["-keyout", "\(name).key", "-out", "\(name).pem"] + arguments,
                in: folder
            )
            for await status in ended {
                guard status == 0 else { throw Unavailable() }
            }
        }

        static func folder() async throws -> URL {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await certify("root", [], in: folder)
            try await certify(
                "leaf",
                ["-CA", "root.pem", "-CAkey", "root.key", "-addext", "subjectAltName=IP:127.0.0.1", "-addext", "basicConstraints=critical,CA:FALSE"],
                in: folder
            )
            return folder
        }

        static func root(in folder: URL) throws -> TLS.Trust {
            try TLS.Trust(pem: Data(contentsOf: folder.appendingPathComponent("root.pem")))
        }

        static func port(_ output: FileHandle) throws -> Int {
            var said = ""
            while !said.contains("ACCEPT") || !said.hasSuffix("\n") {
                let data = output.availableData
                guard !data.isEmpty else { throw Unavailable() }
                said += Swift.String(decoding: data, as: UTF8.self)
            }
            let line = said.split(separator: "\n").first { $0.hasPrefix("ACCEPT") }
            return try #require(line?.split(separator: ":").last.flatMap { Int($0) })
        }

        @Test func `an https answer comes from a server that the trust holds and from no other, and the end is told`() async throws {
            let folder = try await Self.folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let (server, output, _) = try Self.openssl(
                ["s_server", "-accept", "127.0.0.1:0", "-naccept", "2", "-msg", "-www", "-cert", "leaf.pem", "-key", "leaf.key"],
                in: folder
            )
            defer { if server.isRunning { kill(server.processIdentifier, SIGKILL) } }
            let port = try Self.port(output.fileHandleForReading)
            let request = HTTP.Client.HTTP_Client_Network_Tests::Network.Integration.Local.get(port: port, path: "/", scheme: "https")
            let clock = Clock.Test()

            await #expect(throws: HTTP.Client.Error.unreachable) {
                _ = try await Network.whole(request, at: nil, limit: 10, timeout: .seconds(50), clock: clock, trusting: TLS.Trust(anchors: []))
            }
            let response = try await Network.whole(request, at: nil, limit: 10, timeout: .seconds(50), clock: clock, trusting: Self.root(in: folder))
            #expect(response.status == .ok)
            #expect(response.content?.count == 11)
            let said = Swift.String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(said.contains("<<< TLS 1.3, Alert [length 0002], warning close_notify"))
        }

        @Test func `a connection whose server was killed closes all the same`() async throws {
            let folder = try await Self.folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let (server, output, ended) = try Self.openssl(
                ["s_server", "-accept", "127.0.0.1:0", "-naccept", "1", "-rev", "-cert", "leaf.pem", "-key", "leaf.key"],
                in: folder
            )
            defer { if server.isRunning { kill(server.processIdentifier, SIGKILL) } }
            let port = try Self.port(output.fileHandleForReading)
            let target = IETF.RFC.`9110`.Target(unchecked: "https://127.0.0.1:\(port)/")
            let connection = try await Network.Connection.open(Network.Endpoint(target), sending: [], answering: .get, trusting: Self.root(in: folder))
            let line = "unread\n".utf8.map { Byte(bitPattern: $0) }
            kill(server.processIdentifier, SIGSTOP)
            #expect(await connection.sent(line, within: .seconds(50), clock: Clock.Test()))
            kill(server.processIdentifier, SIGKILL)
            for await _ in ended {}
            await connection.close()
            #expect(await !connection.sent(line, within: .seconds(50), clock: Clock.Test()))
        }
    }
#endif
