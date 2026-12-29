import Compression
import Foundation

enum EnrollmentQR {
    private static let prefix = "PD1:"
    private static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8)
    private static let limit = 16 * 1024

    static func encode(_ profile: Data) -> String? {
        guard let compressed = transform(profile, using: compression_encode_buffer) else { return nil }
        let bytes = Array(compressed)
        var encoded: [UInt8] = []
        for index in stride(from: 0, to: bytes.count, by: 2) {
            let hasPair = index + 1 < bytes.count
            let value = hasPair ? Int(bytes[index]) * 256 + Int(bytes[index + 1]) : Int(bytes[index])
            encoded.append(alphabet[value % 45])
            encoded.append(alphabet[(value / 45) % 45])
            if hasPair { encoded.append(alphabet[value / 2025]) }
        }
        guard encoded.count + prefix.utf8.count <= 4_200 else { return nil }
        return prefix + String(decoding: encoded, as: UTF8.self)
    }

    static func decode(_ payload: String) -> Data? {
        guard payload.hasPrefix(prefix), payload.utf8.count <= 4_200 else { return nil }
        let codes = Array(payload.utf8.dropFirst(prefix.utf8.count))
        guard !codes.isEmpty, codes.count % 3 != 1 else { return nil }
        var bytes: [UInt8] = []
        for index in stride(from: 0, to: codes.count, by: 3) {
            guard let first = alphabet.firstIndex(of: codes[index]),
                  let second = alphabet.firstIndex(of: codes[index + 1]) else { return nil }
            var value = first + 45 * second
            if index + 2 < codes.count {
                guard let third = alphabet.firstIndex(of: codes[index + 2]) else { return nil }
                value += 2025 * third
                guard value <= UInt16.max else { return nil }
                bytes.append(UInt8(value / 256))
                bytes.append(UInt8(value % 256))
            } else {
                guard value <= UInt8.max else { return nil }
                bytes.append(UInt8(value))
            }
        }
        return transform(Data(bytes), using: compression_decode_buffer)
    }

    private static func transform(
        _ input: Data,
        using operation: (UnsafeMutablePointer<UInt8>, Int, UnsafePointer<UInt8>, Int, UnsafeMutableRawPointer?, compression_algorithm) -> Int
    ) -> Data? {
        guard !input.isEmpty, input.count < limit else { return nil }
        var output = Data(count: limit)
        let count = output.withUnsafeMutableBytes { destination in
            input.withUnsafeBytes { source in
                operation(destination.bindMemory(to: UInt8.self).baseAddress!, limit,
                          source.bindMemory(to: UInt8.self).baseAddress!, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard count > 0, count < limit else { return nil }
        return output.prefix(count)
    }
}
