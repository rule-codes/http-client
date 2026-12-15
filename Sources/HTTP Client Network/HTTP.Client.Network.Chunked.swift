#if Socket && !AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import HTTP
    import HTTP_Client

    extension HTTP.Client.Network {
        struct Chunked: Sendable {
            private var phase: Phase = .size
        }
    }

    extension HTTP.Client.Network.Chunked {
        static let line = 8 * 1024

        var finished: Bool {
            if case .finished = phase { return true }
            return false
        }

        mutating func decode(_ input: inout [Byte]) throws(HTTP.Client.Error) -> [Byte] {
            var data: [Byte] = []
            var index = input.startIndex
            decoding: while true {
                switch phase {
                case .size:
                    guard let end = Self.end(of: input, from: index) else { break decoding }
                    let count = try Self.size(input[index..<end])
                    index = end + 1
                    phase = count == 0 ? .trailer : .data(count)

                case .data(let remaining):
                    let count = min(remaining, input.endIndex - index)
                    guard count > 0 else { break decoding }
                    data.append(contentsOf: input[index..<(index + count)])
                    index += count
                    phase = count == remaining ? .end : .data(remaining - count)

                case .end:
                    guard let end = Self.end(of: input, from: index) else { break decoding }
                    guard Self.trimmed(input[index..<end]).isEmpty else { throw .malformed }
                    index = end + 1
                    phase = .size

                case .trailer:
                    guard let end = Self.end(of: input, from: index) else { break decoding }
                    let empty = Self.trimmed(input[index..<end]).isEmpty
                    index = end + 1
                    if empty { phase = .finished }

                case .finished:
                    break decoding
                }
            }
            input.removeFirst(index - input.startIndex)
            switch phase {
            case .size, .end, .trailer:
                guard input.count <= Self.line else { throw .malformed }

            case .data, .finished:
                break
            }
            return data
        }

        private static func end(of input: [Byte], from index: Int) -> Int? {
            input[index...].firstIndex { $0.bitPattern == UInt8(ascii: "\n") }
        }

        private static func trimmed(_ line: ArraySlice<Byte>) -> ArraySlice<Byte> {
            line.last?.bitPattern == UInt8(ascii: "\r") ? line.dropLast() : line
        }

        private static func size(_ line: ArraySlice<Byte>) throws(HTTP.Client.Error) -> Int {
            let digits = trimmed(line).prefix { $0.bitPattern != UInt8(ascii: ";") && $0.bitPattern != UInt8(ascii: " ") }
            guard !digits.isEmpty, digits.count <= 15 else { throw .malformed }
            var count = 0
            for digit in digits {
                switch digit.bitPattern {
                case UInt8(ascii: "0")...UInt8(ascii: "9"): count = count << 4 | Int(digit.bitPattern - UInt8(ascii: "0"))
                case UInt8(ascii: "a")...UInt8(ascii: "f"): count = count << 4 | Int(digit.bitPattern - UInt8(ascii: "a") + 10)
                case UInt8(ascii: "A")...UInt8(ascii: "F"): count = count << 4 | Int(digit.bitPattern - UInt8(ascii: "A") + 10)
                default: throw .malformed
                }
            }
            return count
        }
    }
#endif
