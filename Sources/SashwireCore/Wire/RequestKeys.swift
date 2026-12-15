import Foundation

// Protocol 2's keys: the number the CLI gives each request, which its
// reply carries too, and what an error names. The app only echoes ids,
// never makes them.

/// The number the CLI gives a request, echoed in its reply or refusal.
///
/// Sent as a bare JSON number, such as `7`.
public struct RequestID: Hashable, Sendable, Codable, ExpressibleByIntegerLiteral {
    /// The number.
    public let value: UInt32

    /// The largest id, `UInt32.max`.
    public static let largest = RequestID(UInt32.max)

    /// The id `value`.
    public init(_ value: UInt32) {
        self.value = value
    }

    /// The id `value`, written as a literal.
    public init(integerLiteral value: UInt32) {
        self.init(value)
    }

    /// Decodes a bare number; anything that isn't a `UInt32` throws.
    public init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(UInt32.self))
    }

    /// Encodes the bare number.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

// The body of a request or of its reply: the payload's fields, with the
// request's id beside them. The payload must encode through a keyed
// container and have no `requestID` key of its own.
//
//     {"requestID":7}                          listRequest: NoFields
//     {"requestID":5,"windowID":42}            menuRequest: WindowRef
//     {"apps":[],"requestID":7}                listReply: AppList
struct Requested<Payload: JSONPayload>: JSONPayload {
    private enum CodingKeys: String, CodingKey {
        case requestID
    }

    let requestID: RequestID
    let payload: Payload

    init(_ requestID: RequestID, _ payload: Payload) {
        self.requestID = requestID
        self.payload = payload
    }

    // The payload reads its own keys from the same object.
    init(from decoder: any Decoder) throws {
        payload = try Payload(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try container.decode(RequestID.self, forKey: .requestID)
    }

    // The payload writes its keys, then the id joins them in one object.
    func encode(to encoder: any Encoder) throws {
        try payload.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(requestID, forKey: .requestID)
    }

    // The id is a UInt32 once decoded: only the payload has limits.
    func validate() throws(WireError) {
        try payload.validate()
    }
}

// The payload of a request that names nothing but its id.
struct NoFields: JSONPayload {
    // No fields: nothing to check.
    func validate() throws(WireError) {}
}

/// What an error is about: the request it refuses or the window it names.
public enum ErrorKey: Hashable, Sendable {
    /// Refuses the request with this id.
    case request(RequestID)

    /// About the window with this ID.
    case window(UInt32)
}

// An error's key travels as at most one of `requestID` and `windowID`,
// beside `code` and `message`:
//
//     {"code":"internal","message":"busy","requestID":7}
//     {"code":"noSuchWindow","message":"gone","windowID":42}
//     {"code":"internal","message":"busy"}
extension ErrorReply {
    private enum CodingKeys: String, CodingKey {
        case code, message, requestID, windowID
    }

    /// Decodes an error. Throws when it names both a request and a window,
    /// or when a present id isn't a `UInt32` (null included).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let code = try container.decode(ErrorCode.self, forKey: .code)
        let message = try container.decode(String.self, forKey: .message)
        try self.init(code: code, message: message, key: Self.key(in: container))
    }

    /// Encodes the code, the message and the key's one id, if any.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(code, forKey: .code)
        try container.encode(message, forKey: .message)
        switch key {
        case .request(let id):
            try container.encode(id, forKey: .requestID)
        case .window(let windowID):
            try container.encode(windowID, forKey: .windowID)
        case nil:
            break
        }
    }

    // The key `container` names. A present key is decoded, not skipped
    // when null, so null is refused like any other non-UInt32.
    private static func key(
        in container: KeyedDecodingContainer<CodingKeys>
    ) throws -> ErrorKey? {
        let request = try id(RequestID.self, .requestID, in: container)
        let window = try id(UInt32.self, .windowID, in: container)
        switch (request, window) {
        case (let id?, nil):
            return .request(id)
        case (nil, let windowID?):
            return .window(windowID)
        case (nil, nil):
            return nil
        case (.some, .some):
            throw DecodingError.dataCorruptedError(
                forKey: .windowID, in: container,
                debugDescription: "An error names both a request and a window.")
        }
    }

    // The id under `key`, or nil when the key is absent.
    private static func id<ID: Decodable>(
        _ type: ID.Type, _ key: CodingKeys, in container: KeyedDecodingContainer<CodingKeys>
    ) throws -> ID? {
        guard container.contains(key) else {
            return nil
        }

        return try container.decode(type, forKey: key)
    }
}
