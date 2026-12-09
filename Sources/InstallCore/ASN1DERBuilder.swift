import Foundation

/// Minimal, spec-compliant ASN.1 DER encoder for building X.509 v3 certificates natively on iOS.
public enum ASN1DERBuilder {
    public static func encodeLength(_ length: Int) -> Data {
        if length < 0x80 {
            return Data([UInt8(length)])
        }
        var bytes: [UInt8] = []
        var value = length
        while value > 0 {
            bytes.insert(UInt8(value & 0xFF), at: 0)
            value >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    public static func tlv(tag: UInt8, content: Data) -> Data {
        var out = Data([tag])
        out.append(encodeLength(content.count))
        out.append(content)
        return out
    }

    public static func sequence(_ elements: [Data]) -> Data {
        var body = Data()
        for el in elements { body.append(el) }
        return tlv(tag: 0x30, content: body)
    }

    public static func set(_ elements: [Data]) -> Data {
        var body = Data()
        for el in elements { body.append(el) }
        return tlv(tag: 0x31, content: body)
    }

    public static func boolean(_ value: Bool) -> Data {
        tlv(tag: 0x01, content: Data([value ? 0xFF : 0x00]))
    }

    public static func integer(_ value: UInt64) -> Data {
        if value == 0 {
            return tlv(tag: 0x02, content: Data([0x00]))
        }
        var bytes: [UInt8] = []
        var v = value
        while v > 0 {
            bytes.insert(UInt8(v & 0xFF), at: 0)
            v >>= 8
        }
        return positiveInteger(Data(bytes))
    }

    public static func positiveInteger(_ rawBytes: Data) -> Data {
        var trimmed = rawBytes
        while trimmed.count > 1 && trimmed.first == 0x00 {
            trimmed.removeFirst()
        }
        if trimmed.isEmpty {
            return tlv(tag: 0x02, content: Data([0x00]))
        }
        if let first = trimmed.first, (first & 0x80) != 0 {
            trimmed.insert(0x00, at: 0)
        }
        return tlv(tag: 0x02, content: trimmed)
    }

    public static func bitString(_ data: Data) -> Data {
        var content = Data([0x00]) // 0 unused bits
        content.append(data)
        return tlv(tag: 0x03, content: content)
    }

    public static func octetString(_ data: Data) -> Data {
        tlv(tag: 0x04, content: data)
    }

    public static func null() -> Data {
        Data([0x05, 0x00])
    }

    public static func oid(_ arcs: [UInt32]) -> Data {
        precondition(arcs.count >= 2, "OID must have at least two arcs.")
        var body = Data([UInt8(arcs[0] * 40 + arcs[1])])
        for arc in arcs.dropFirst(2) {
            body.append(encodeBase128(arc))
        }
        return tlv(tag: 0x06, content: body)
    }

    public static func utf8String(_ string: String) -> Data {
        tlv(tag: 0x0C, content: Data(string.utf8))
    }

    public static func printableString(_ string: String) -> Data {
        tlv(tag: 0x13, content: Data(string.utf8))
    }

    public static func utcTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyMMddHHmmss'Z'"
        return tlv(tag: 0x17, content: Data(formatter.string(from: date).utf8))
    }

    public static func explicitTag(_ number: UInt8, content: Data) -> Data {
        tlv(tag: 0xA0 | (number & 0x1F), content: content)
    }

    public static func contextPrimitive(_ number: UInt8, content: Data) -> Data {
        tlv(tag: 0x80 | (number & 0x1F), content: content)
    }

    private static func encodeBase128(_ value: UInt32) -> Data {
        var chunks: [UInt8] = [UInt8(value & 0x7F)]
        var remaining = value >> 7
        while remaining > 0 {
            chunks.insert(UInt8((remaining & 0x7F) | 0x80), at: 0)
            remaining >>= 7
        }
        return Data(chunks)
    }
}
