public import Byte
public import HTTP
public import IETF_RFC_3986
public import IETF_RFC_6750
public import IETF_RFC_7617
public import IETF_RFC_9110

extension HTTP {
    // UNFROZEN: a client is a set of capabilities, and more will be added
    public struct Client: Sendable {
        let sending: @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]>

        public let streaming: HTTP.Client.Streaming

        public init(
            send: @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]>,
            streaming: HTTP.Client.Streaming
        ) {
            self.sending = send
            self.streaming = streaming
        }
    }
}

extension HTTP.Client {
    public init(
        send: @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]>
    ) {
        self.init(
            send: send,
            streaming: HTTP.Client.Streaming { request throws(HTTP.Client.Error) in
                let response = try await send(request)
                return IETF.RFC.`9110`.Message.Response(
                    status: response.status,
                    reason: response.reason,
                    headers: response.headers,
                    content: response.content.map { HTTP.Client.Body(chunks: [$0]) },
                    trailers: response.trailers
                )
            }
        )
    }

    public init(streaming: HTTP.Client.Streaming) {
        self.init(
            send: { request throws(HTTP.Client.Error) in
                let response = try await streaming.send(request)
                var content: [Byte]?
                var trailers = response.trailers
                if let body = response.content {
                    let whole = try await body.whole()
                    content = whole.content
                    trailers = IETF.RFC.`9110`.Message.Trailers(Array(trailers) + Array(whole.trailers))
                }
                return IETF.RFC.`9110`.Message.Response(
                    status: response.status,
                    reason: response.reason,
                    headers: response.headers,
                    content: content,
                    trailers: trailers
                )
            },
            streaming: streaming
        )
    }
}

extension HTTP.Client {
    public func send(
        _ request: IETF.RFC.`9110`.Message.Request<[Byte]>
    ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
        try await sending(request)
    }

    public func stream(
        _ request: IETF.RFC.`9110`.Message.Request<[Byte]>
    ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<HTTP.Client.Body> {
        try await streaming.send(request)
    }

    public func stream(
        uploading request: IETF.RFC.`9110`.Message.Request<HTTP.Client.Body>
    ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<HTTP.Client.Body> {
        try await streaming.upload(request)
    }
}

extension HTTP.Client {
    public static func answered(
        by answer: @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) async -> IETF.RFC.`9110`.Message.Response<[Byte]>
    ) -> Self {
        Self { request throws(HTTP.Client.Error) in
            await answer(request)
        }
    }
}

extension HTTP.Client {
    public func bearer(_ token: IETF.RFC.`6750`.Bearer) throws(IETF.RFC.`9110`.Field.Error) -> Self {
        try authorized(by: token.authorizationHeaderValue())
    }

    public func basic(_ credentials: IETF.RFC.`7617`.Basic) throws(IETF.RFC.`9110`.Field.Error) -> Self {
        try authorized(by: credentials.authorizationHeaderValue())
    }

    private func authorized(by authorization: String) throws(IETF.RFC.`9110`.Field.Error) -> Self {
        let field = IETF.RFC.`9110`.Field(name: .authorization, value: try .init(authorization))
        return prepared { request throws(HTTP.Client.Error) in
            var request = request
            request.headers.remove(.authorization)
            request.headers.append(field)
            return request
        }
    }
}

extension HTTP.Client {
    public func header(_ field: IETF.RFC.`9110`.Field) -> Self {
        prepared { request throws(HTTP.Client.Error) in
            guard request.headers[field.name].isEmpty else { return request }
            var request = request
            request.headers.append(field)
            return request
        }
    }
}

extension HTTP.Client {
    public func prepared(
        by prepare: @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>) throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Request<[Byte]>
    ) -> Self {
        let streaming = self.streaming
        return Self(
            send: { [sending] request throws(HTTP.Client.Error) in
                try await sending(prepare(request))
            },
            streaming: HTTP.Client.Streaming(
                send: { request throws(HTTP.Client.Error) in
                    try await streaming.send(prepare(request))
                },
                upload: { request throws(HTTP.Client.Error) in
                    try await streaming.upload(prepare(request.holding(nil)), else: request.content)
                }
            )
        )
    }

    public func prepared(
        knowing prepare:
            @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>, HTTP.Client.Body.Presence) throws(HTTP.Client.Error) ->
            IETF.RFC.`9110`.Message.Request<[Byte]>
    ) -> Self {
        let streaming = self.streaming
        return Self(
            send: { [sending] request throws(HTTP.Client.Error) in
                try await sending(prepare(request, request.content == nil ? .absent : .whole))
            },
            streaming: HTTP.Client.Streaming(
                send: { request throws(HTTP.Client.Error) in
                    try await streaming.send(prepare(request, request.content == nil ? .absent : .whole))
                },
                upload: { request throws(HTTP.Client.Error) in
                    let presence = request.content.map { HTTP.Client.Body.Presence.streamed(length: $0.length) } ?? .absent
                    return try await streaming.upload(prepare(request.holding(nil), presence), else: request.content)
                }
            )
        )
    }
}

extension HTTP.Client {
    public func origin(_ origin: IETF.RFC.`3986`.URI, and others: [IETF.RFC.`3986`.URI] = [], prefix placement: HTTP.Client.Prefix = .written) -> Self {
        let admitted = others.compactMap(HTTP.Client.Redirect.origin(of:))
        return prepared { request throws(HTTP.Client.Error) in
            if case .resource(let address) = request.target, let theirs = HTTP.Client.Redirect.origin(of: address),
                admitted.contains(theirs)
            {
                return request
            }
            var base = origin
            let reference: String
            if case .resource(let address) = request.target {
                guard address.scheme == nil, let authority = address.authority, address.port == nil, address.unheldPort == nil
                else { throw .malformed }
                if case .written = placement {
                    base =
                        if let taken = authority.userinfo {
                            try origin.moved(to: authority.host, from: taken.description)
                        } else {
                            try origin.prefixed(by: authority.host)
                        }
                }
                reference = address.pathAndQuery
            } else {
                guard case .origin = request.target, let written = request.target.reference else { throw .malformed }
                reference = written
            }
            var request = request
            do {
                request.target = .resource(try base.resolve(reference))
            } catch {
                throw .malformed
            }
            return request
        }
    }
}

extension IETF.RFC.`3986`.URI {
    fileprivate func moved(to template: Host, from pattern: String) throws(HTTP.Client.Error) -> Self {
        guard case .registeredName(let template) = template, case .registeredName(let own)? = host, let scheme, let base
        else { throw .malformed }
        let labels = { (text: String) in text.split(separator: ".", omittingEmptySubsequences: false) }
        let (wanted, given) = (labels(pattern), labels(own))
        guard wanted.count == given.count else { throw .malformed }
        var taken: [String: Substring] = [:]
        for (part, label) in zip(wanted, given) {
            if part.lowercased().hasPrefix("%7b"), part.lowercased().hasSuffix("%7d"), !label.isEmpty {
                taken[part.lowercased()] = label
            } else {
                guard part.lowercased() == label.lowercased() else { throw .malformed }
            }
        }
        var moved: [Substring] = []
        for part in labels(template) {
            guard part.hasPrefix("%") else {
                moved.append(part)
                continue
            }
            guard let label = taken[part.lowercased()] else { throw .malformed }
            moved.append(label)
        }
        let rest = base.value.dropFirst(scheme.value.count + 3)
        do throws(IETF.RFC.`3986`.Error) {
            return try Self("\(scheme.value)://\(moved.joined(separator: "."))\(rest.drop(while: { $0 != ":" && $0 != "/" }))")
        } catch {
            throw .malformed
        }
    }

    fileprivate func prefixed(by prefix: Host) throws(HTTP.Client.Error) -> Self {
        guard case .registeredName? = host, case .registeredName(let prefix) = prefix, let scheme, let base else { throw .malformed }
        do throws(IETF.RFC.`3986`.Error) {
            return try Self("\(scheme.value)://\(prefix)\(base.value.dropFirst(scheme.value.count + 3))")
        } catch {
            throw .malformed
        }
    }
}

extension HTTP.Client.Streaming {
    fileprivate func upload(
        _ prepared: IETF.RFC.`9110`.Message.Request<[Byte]>,
        else content: HTTP.Client.Body?
    ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<HTTP.Client.Body> {
        try await upload(prepared.holding(prepared.content.map { HTTP.Client.Body(chunks: [$0]) } ?? content))
    }
}
