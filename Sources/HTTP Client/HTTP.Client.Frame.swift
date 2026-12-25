public import Byte
public import HTTP
public import IETF_RFC_9110

extension HTTP.Client {
    public enum Frame {}
}

extension HTTP.Client.Frame {
    public static func request(_ request: IETF.RFC.`9110`.Message.Request<[Byte]>) -> [UInt8] {
        let content = request.content ?? []
        var frame: [UInt8] = []
        frame.reserveCapacity(256 + content.count)
        append(request.method.description, to: &frame)
        append("\n", to: &frame)
        append(request.target.reference ?? "/", to: &frame)
        append("\n", to: &frame)
        append(request.headers, to: &frame)
        append("\n", to: &frame)
        frame.append(contentsOf: content.lazy.map(\.bitPattern))
        return frame
    }

    public static func response(_ response: IETF.RFC.`9110`.Message.Response<[Byte]>) -> [UInt8] {
        let content = response.content ?? []
        var frame: [UInt8] = []
        frame.reserveCapacity(256 + content.count)
        append(String(response.status.code), to: &frame)
        append("\n", to: &frame)
        append(response.headers, to: &frame)
        append("\n", to: &frame)
        frame.append(contentsOf: content.lazy.map(\.bitPattern))
        return frame
    }

    public static func response(_ bytes: [UInt8]) throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
        var lines: [ArraySlice<UInt8>] = []
        var start = 0
        var index = 0
        var bodyStart: Int?
        while index < bytes.count {
            if bytes[index] == 0x0A {
                let line = bytes[start..<index]
                if line.isEmpty, !lines.isEmpty {
                    bodyStart = index + 1
                    break
                }
                lines.append(line)
                start = index + 1
            }
            index += 1
        }
        guard let bodyStart, let statusLine = lines.first, let code = Int(String(decoding: statusLine, as: UTF8.self)) else {
            throw .malformed
        }
        var fields: [IETF.RFC.`9110`.Field] = []
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: 0x3A) else { throw .malformed }
            let name = String(decoding: line[..<colon], as: UTF8.self)
            let value = line[(colon + 1)...].map { Byte(bitPattern: $0) }
            do {
                fields.append(IETF.RFC.`9110`.Field(name: try .init(name), value: try .init(value)))
            } catch {
                throw .malformed
            }
        }
        let body = bytes[bodyStart...].map { Byte(bitPattern: $0) }
        return IETF.RFC.`9110`.Message.Response(
            status: IETF.RFC.`9110`.Status(code),
            headers: IETF.RFC.`9110`.Message.Headers(fields),
            content: body.isEmpty ? nil : body
        )
    }

    private static func append(_ text: String, to frame: inout [UInt8]) {
        frame.append(contentsOf: text.utf8)
    }

    private static func append(_ headers: IETF.RFC.`9110`.Message.Headers, to frame: inout [UInt8]) {
        for field in headers {
            append(field.name.description, to: &frame)
            append(": ", to: &frame)
            if field.value.isText {
                append(field.value.text, to: &frame)
            } else {
                frame.append(contentsOf: field.value.bytes.lazy.map(\.bitPattern))
            }
            append("\n", to: &frame)
        }
    }
}
