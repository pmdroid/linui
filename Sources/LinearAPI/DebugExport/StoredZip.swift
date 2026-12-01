import Foundation

/// Writes a zip archive with every file stored uncompressed. Debug bundles
/// are small text files, and Finder, `unzip` and `ditto` all open it.
public enum StoredZip {
    public struct Entry: Equatable, Sendable {
        public var path: String
        public var data: Data

        public init(path: String, data: Data) {
            self.path = path
            self.data = data
        }
    }

    public static func archive(_ entries: [Entry], modified: Date) -> Data {
        let (time, date) = dosTimestamp(modified)
        var output = Data()
        var central = Data()
        for entry in entries {
            let name = Data(entry.path.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(output.count)

            output.append(le32: 0x0403_4B50)
            output.append(le16: 20) // version needed
            output.append(le16: 0x0800) // UTF-8 names
            output.append(le16: 0) // stored
            output.append(le16: time)
            output.append(le16: date)
            output.append(le32: crc)
            output.append(le32: size)
            output.append(le32: size)
            output.append(le16: UInt16(name.count))
            output.append(le16: 0) // extra
            output.append(name)
            output.append(entry.data)

            central.append(le32: 0x0201_4B50)
            central.append(le16: 20) // made by
            central.append(le16: 20) // needed
            central.append(le16: 0x0800)
            central.append(le16: 0)
            central.append(le16: time)
            central.append(le16: date)
            central.append(le32: crc)
            central.append(le32: size)
            central.append(le32: size)
            central.append(le16: UInt16(name.count))
            central.append(le16: 0) // extra
            central.append(le16: 0) // comment
            central.append(le16: 0) // disk
            central.append(le16: 0) // internal attributes
            central.append(le32: 0) // external attributes
            central.append(le32: offset)
            central.append(name)
        }
        let centralOffset = UInt32(output.count)
        output.append(central)
        output.append(le32: 0x0605_4B50)
        output.append(le16: 0)
        output.append(le16: 0)
        output.append(le16: UInt16(entries.count))
        output.append(le16: UInt16(entries.count))
        output.append(le32: UInt32(central.count))
        output.append(le32: centralOffset)
        output.append(le16: 0)
        return output
    }

    /// Reads back an archive `archive(_:modified:)` wrote. For tests.
    public static func entries(in archive: Data) -> [Entry]? {
        let bytes = [UInt8](archive)
        var entries: [Entry] = []
        var index = 0
        while index + 30 <= bytes.count, read32(bytes, index) == 0x0403_4B50 {
            let size = Int(read32(bytes, index + 18))
            let nameLength = Int(read16(bytes, index + 26))
            let extraLength = Int(read16(bytes, index + 28))
            let nameStart = index + 30
            let dataStart = nameStart + nameLength + extraLength
            guard dataStart + size <= bytes.count,
                  let path = String(bytes: bytes[nameStart ..< nameStart + nameLength], encoding: .utf8)
            else {
                return nil
            }
            let data = Data(bytes[dataStart ..< dataStart + size])
            guard crc32(data) == read32(bytes, index + 14) else {
                return nil
            }
            entries.append(Entry(path: path, data: data))
            index = dataStart + size
        }
        return entries
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static let crcTable: [UInt32] = (0 ..< 256).map { index in
        var value = UInt32(index)
        for _ in 0 ..< 8 {
            value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
        return value
    }

    private static func dosTimestamp(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(0, (parts.year ?? 1980) - 1980)
        let time = ((parts.hour ?? 0) << 11) | ((parts.minute ?? 0) << 5) | ((parts.second ?? 0) / 2)
        let day = (year << 9) | ((parts.month ?? 1) << 5) | (parts.day ?? 1)
        return (UInt16(truncatingIfNeeded: time), UInt16(truncatingIfNeeded: day))
    }

    private static func read16(_ bytes: [UInt8], _ index: Int) -> UInt16 {
        UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
    }

    private static func read32(_ bytes: [UInt8], _ index: Int) -> UInt32 {
        UInt32(read16(bytes, index)) | UInt32(read16(bytes, index + 2)) << 16
    }
}

private extension Data {
    mutating func append(le16 value: UInt16) {
        append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8)])
    }

    mutating func append(le32 value: UInt32) {
        append(le16: UInt16(value & 0xFFFF))
        append(le16: UInt16(value >> 16))
    }
}
