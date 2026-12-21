import Foundation

/// Problems with a ZIP file.
enum ZipError: Error {
    /// Not a ZIP file at all.
    case notAZip
    /// A ZIP file this reader does not handle (compressed or encrypted entries).
    case unsupported
    /// The file is cut short, or its contents do not match their checksum.
    case damaged
}

/// CRC-32 as used by ZIP, eight bytes at a time.
struct CRC32 {
    private(set) var value: UInt32 = 0

    private static let table: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 8 * 256)
        for index in 0..<256 {
            var crc = UInt32(index)
            for _ in 0..<8 {
                crc = crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1
            }
            table[index] = crc
        }
        for index in 0..<256 {
            for slice in 1..<8 {
                let previous = table[(slice - 1) * 256 + index]
                table[slice * 256 + index] = (previous >> 8) ^ table[Int(previous & 0xFF)]
            }
        }
        return table
    }()

    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        guard var pointer = bytes.baseAddress else { return }
        var count = bytes.count
        var crc = ~value
        Self.table.withUnsafeBufferPointer { table in
            while count >= 8 {
                let one = UInt32(littleEndian: pointer.loadUnaligned(as: UInt32.self)) ^ crc
                let two = UInt32(littleEndian: pointer.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
                let first = table[7 * 256 + Int(one & 0xFF)] ^ table[6 * 256 + Int((one >> 8) & 0xFF)]
                let second = table[5 * 256 + Int((one >> 16) & 0xFF)] ^ table[4 * 256 + Int(one >> 24)]
                let third = table[3 * 256 + Int(two & 0xFF)] ^ table[2 * 256 + Int((two >> 8) & 0xFF)]
                let fourth = table[256 + Int((two >> 16) & 0xFF)] ^ table[Int(two >> 24)]
                crc = first ^ second ^ third ^ fourth
                pointer += 8
                count -= 8
            }
            while count > 0 {
                let byte = UInt32(pointer.load(as: UInt8.self))
                crc = table[Int((crc ^ byte) & 0xFF)] ^ (crc >> 8)
                pointer += 1
                count -= 1
            }
        }
        value = ~crc
    }

    mutating func update(_ data: Data) {
        data.withUnsafeBytes { update($0) }
    }
}

/// Little-endian fields for ZIP records.
private struct ByteWriter {
    var data = Data()

    mutating func u16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    mutating func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    mutating func u64(_ value: UInt64) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    mutating func bytes(_ value: [UInt8]) { data.append(contentsOf: value) }
}

private struct ByteReader {
    let bytes: [UInt8]

    init(_ data: Data) { bytes = [UInt8](data) }

    var count: Int { bytes.count }
    func u16(_ at: Int) -> UInt16 { UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8 }
    func u32(_ at: Int) -> UInt32 { UInt32(u16(at)) | UInt32(u16(at + 2)) << 16 }
    func u64(_ at: Int) -> UInt64 { UInt64(u32(at)) | UInt64(u32(at + 4)) << 32 }
    func slice(_ at: Int, _ length: Int) -> ArraySlice<UInt8> { bytes[at..<(at + length)] }
}

/// Writes a ZIP file one entry at a time. Entries are stored as they are (photos are already
/// compressed), so any ZIP tool can open the file. ZIP64 records are added only where a size, an
/// offset or the number of entries needs them; `forceZip64` adds them everywhere (for tests).
final class ZipWriter {
    static let chunkSize = 1 << 20
    private static let utf8Names: UInt16 = 0x0800
    private static let max32: UInt64 = 0xFFFF_FFFF

    private struct Entry {
        let name: [UInt8]
        let crc: UInt32
        let size: UInt64
        let offset: UInt64
        let time: UInt16
        let date: UInt16
    }

    private let handle: FileHandle
    private let forceZip64: Bool
    private var offset: UInt64 = 0
    private var entries: [Entry] = []
    private var isClosed = false

    init(url: URL, forceZip64: Bool = false) throws {
        // The archive holds copies of the photos, so it gets the same protection as they have.
        guard FileManager.default.createFile(atPath: url.path, contents: nil,
                                             attributes: [.protectionKey: FileProtectionType.complete]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: url)
        self.forceZip64 = forceZip64
    }

    deinit {
        if !isClosed { try? handle.close() }
    }

    func add(name: String, data: Data, modified: Date) throws {
        var crc = CRC32()
        crc.update(data)
        let start = try writeLocalHeader(name: name, size: UInt64(data.count), crc: crc.value, modified: modified)
        try write(data)
        entries.append(Entry(name: start.name, crc: crc.value, size: UInt64(data.count), offset: start.offset,
                             time: start.time, date: start.date))
    }

    /// Adds a file, read in pieces. `didCopy` gets the size of each piece and can throw to stop.
    func add(name: String, contentsOf url: URL, modified: Date, didCopy: (Int) throws -> Void) throws {
        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        let size = try source.seekToEnd()
        try source.seek(toOffset: 0)
        let start = try writeLocalHeader(name: name, size: size, crc: 0, modified: modified)
        var crc = CRC32()
        var copied: UInt64 = 0
        while copied < size {
            let wanted = Int(min(UInt64(Self.chunkSize), size - copied))
            guard let chunk = try source.read(upToCount: wanted), !chunk.isEmpty else { throw ZipError.damaged }
            crc.update(chunk)
            try write(chunk)
            copied += UInt64(chunk.count)
            try didCopy(chunk.count)
        }
        // The checksum is known only now; it goes back into the header written before the data.
        try handle.seek(toOffset: start.offset + 14)
        var field = ByteWriter()
        field.u32(crc.value)
        try handle.write(contentsOf: field.data)
        try handle.seek(toOffset: offset)
        entries.append(Entry(name: start.name, crc: crc.value, size: size, offset: start.offset,
                             time: start.time, date: start.date))
    }

    /// Writes the central directory and closes the file.
    func finish() throws {
        let directoryStart = offset
        for entry in entries {
            let size64 = forceZip64 || entry.size >= Self.max32
            let offset64 = forceZip64 || entry.offset >= Self.max32
            var extra = ByteWriter()
            if size64 || offset64 {
                extra.u16(0x0001)
                extra.u16(UInt16((size64 ? 16 : 0) + (offset64 ? 8 : 0)))
                if size64 {
                    extra.u64(entry.size)
                    extra.u64(entry.size)
                }
                if offset64 { extra.u64(entry.offset) }
            }
            var record = ByteWriter()
            record.u32(0x0201_4B50)
            record.u16(0x0300 | 45) // made by: Unix, ZIP 4.5
            record.u16(size64 || offset64 ? 45 : 20)
            record.u16(Self.utf8Names)
            record.u16(0) // stored
            record.u16(entry.time)
            record.u16(entry.date)
            record.u32(entry.crc)
            record.u32(size64 ? UInt32.max : UInt32(entry.size))
            record.u32(size64 ? UInt32.max : UInt32(entry.size))
            record.u16(UInt16(entry.name.count))
            record.u16(UInt16(extra.data.count))
            record.u16(0) // comment
            record.u16(0) // disk
            record.u16(0) // internal attributes
            record.u32(UInt32(0o100644) << 16) // a regular file, rw-r--r--
            record.u32(offset64 ? UInt32.max : UInt32(entry.offset))
            record.bytes(entry.name)
            record.data.append(extra.data)
            try write(record.data)
        }
        let directorySize = offset - directoryStart
        let count = UInt64(entries.count)
        let needs64 = forceZip64 || count >= 0xFFFF || directoryStart >= Self.max32 || directorySize >= Self.max32
        if needs64 {
            let recordOffset = offset
            var record = ByteWriter()
            record.u32(0x0606_4B50)
            record.u64(44)
            record.u16(0x0300 | 45)
            record.u16(45)
            record.u32(0)
            record.u32(0)
            record.u64(count)
            record.u64(count)
            record.u64(directorySize)
            record.u64(directoryStart)
            record.u32(0x0706_4B50)
            record.u32(0)
            record.u64(recordOffset)
            record.u32(1)
            try write(record.data)
        }
        var end = ByteWriter()
        end.u32(0x0605_4B50)
        end.u16(0)
        end.u16(0)
        end.u16(count >= 0xFFFF ? UInt16.max : UInt16(count))
        end.u16(count >= 0xFFFF ? UInt16.max : UInt16(count))
        end.u32(directorySize >= Self.max32 ? UInt32.max : UInt32(directorySize))
        end.u32(directoryStart >= Self.max32 ? UInt32.max : UInt32(directoryStart))
        end.u16(0)
        try write(end.data)
        isClosed = true
        try handle.close()
    }

    private struct LocalHeader {
        let name: [UInt8]
        let offset: UInt64
        let time: UInt16
        let date: UInt16
    }

    private func writeLocalHeader(name: String, size: UInt64, crc: UInt32, modified: Date) throws -> LocalHeader {
        let nameBytes = Array(name.utf8)
        guard !nameBytes.isEmpty, nameBytes.count < 0xFFFF else { throw ZipError.unsupported }
        let (time, date) = Self.dosTime(modified)
        let size64 = forceZip64 || size >= Self.max32
        var header = ByteWriter()
        header.u32(0x0403_4B50)
        header.u16(size64 ? 45 : 20)
        header.u16(Self.utf8Names)
        header.u16(0) // stored
        header.u16(time)
        header.u16(date)
        header.u32(crc)
        header.u32(size64 ? UInt32.max : UInt32(size))
        header.u32(size64 ? UInt32.max : UInt32(size))
        header.u16(UInt16(nameBytes.count))
        header.u16(size64 ? 20 : 0)
        header.bytes(nameBytes)
        if size64 {
            header.u16(0x0001)
            header.u16(16)
            header.u64(size)
            header.u64(size)
        }
        let start = offset
        try write(header.data)
        return LocalHeader(name: nameBytes, offset: start, time: time, date: date)
    }

    private func write(_ data: Data) throws {
        try handle.write(contentsOf: data)
        offset += UInt64(data.count)
    }

    /// MS-DOS date and time (local time, two-second steps, 1980–2107).
    static func dosTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        guard let year = parts.year, year >= 1980, year <= 2107 else { return (0, 0x21) }
        let time = (parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | (parts.second ?? 0) / 2
        let day = (year - 1980) << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1)
        return (UInt16(time), UInt16(day))
    }
}

/// Reads ZIP files whose entries are stored without compression, such as those `ZipWriter` makes.
final class ZipReader {
    struct Entry {
        let name: String
        let crc: UInt32
        let size: UInt64
        /// The bytes the entry takes in the file (the same as `size` for the entries read here).
        let compressedSize: UInt64
        fileprivate let method: UInt16
        fileprivate let flags: UInt16
        fileprivate let headerOffset: UInt64
    }

    private(set) var entries: [String: Entry] = [:]
    private let handle: FileHandle
    private let length: UInt64
    private var directoryStart: UInt64 = 0

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        length = try handle.seekToEnd()
        try readDirectory()
    }

    deinit {
        try? handle.close()
    }

    /// A small entry in memory, checked against its checksum.
    func data(of entry: Entry, limit: Int) throws -> Data {
        guard entry.size <= UInt64(limit) else { throw ZipError.unsupported }
        let data = try read(at: try dataStart(of: entry), count: Int(entry.size))
        var crc = CRC32()
        crc.update(data)
        guard crc.value == entry.crc else { throw ZipError.damaged }
        return data
    }

    /// Copies an entry to a new file and checks it. Nothing is left at `destination` if this fails.
    func extract(_ entry: Entry, to destination: URL, protection: FileProtectionType? = nil,
                 didCopy: (Int) throws -> Void) throws {
        let start = try dataStart(of: entry)
        let attributes: [FileAttributeKey: Any]? = protection.map { [.protectionKey: $0] }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil, attributes: attributes) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            try handle.seek(toOffset: start)
            var crc = CRC32()
            var remaining = entry.size
            while remaining > 0 {
                let wanted = Int(min(UInt64(ZipWriter.chunkSize), remaining))
                guard let chunk = try handle.read(upToCount: wanted), !chunk.isEmpty else { throw ZipError.damaged }
                crc.update(chunk)
                try output.write(contentsOf: chunk)
                remaining -= UInt64(chunk.count)
                try didCopy(chunk.count)
            }
            guard crc.value == entry.crc else { throw ZipError.damaged }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private func read(at position: UInt64, count: Int) throws -> Data {
        guard position <= length, UInt64(count) <= length - position else { throw ZipError.damaged }
        try handle.seek(toOffset: position)
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else { throw ZipError.damaged }
        return data
    }

    private func dataStart(of entry: Entry) throws -> UInt64 {
        guard entry.flags & 0x0001 == 0, entry.method == 0, entry.compressedSize == entry.size else {
            throw ZipError.unsupported
        }
        let header = ByteReader(try read(at: entry.headerOffset, count: 30))
        guard header.u32(0) == 0x0403_4B50 else { throw ZipError.damaged }
        let start = entry.headerOffset + 30 + UInt64(header.u16(26)) + UInt64(header.u16(28))
        guard start <= directoryStart, entry.size <= directoryStart - start else { throw ZipError.damaged }
        return start
    }

    private func readDirectory() throws {
        guard length >= 22 else { throw ZipError.notAZip }
        // The end record is at the very end, followed only by a comment of up to 65,535 bytes.
        let tailLength = Int(min(length, 22 + 0xFFFF))
        let tailStart = length - UInt64(tailLength)
        let tail = ByteReader(try read(at: tailStart, count: tailLength))
        var found: Int?
        var index = tailLength - 22
        while index >= 0 {
            if tail.u32(index) == 0x0605_4B50, Int(tail.u16(index + 20)) == tailLength - index - 22 {
                found = index
                break
            }
            index -= 1
        }
        guard let end = found else { throw ZipError.notAZip }
        var count = UInt64(tail.u16(end + 10))
        var size = UInt64(tail.u32(end + 12))
        var start = UInt64(tail.u32(end + 16))
        let endOffset = tailStart + UInt64(end)
        if endOffset >= 20 {
            let locator = ByteReader(try read(at: endOffset - 20, count: 20))
            if locator.u32(0) == 0x0706_4B50 {
                let record = ByteReader(try read(at: locator.u64(8), count: 56))
                guard record.u32(0) == 0x0606_4B50 else { throw ZipError.damaged }
                count = record.u64(32)
                size = record.u64(40)
                start = record.u64(48)
            }
        }
        guard count <= 1_000_000, size <= 512 << 20, start <= endOffset, size <= endOffset - start else {
            throw ZipError.damaged
        }
        directoryStart = start
        let directory = ByteReader(try read(at: start, count: Int(size)))
        var position = 0
        for _ in 0..<count {
            guard position + 46 <= directory.count, directory.u32(position) == 0x0201_4B50 else {
                throw ZipError.damaged
            }
            let flags = directory.u16(position + 8)
            let method = directory.u16(position + 10)
            let crc = directory.u32(position + 16)
            var compressed = UInt64(directory.u32(position + 20))
            var uncompressed = UInt64(directory.u32(position + 24))
            let nameLength = Int(directory.u16(position + 28))
            let extraLength = Int(directory.u16(position + 30))
            let commentLength = Int(directory.u16(position + 32))
            var headerOffset = UInt64(directory.u32(position + 42))
            let nameStart = position + 46
            let extraStart = nameStart + nameLength
            let extraEnd = extraStart + extraLength
            let next = extraEnd + commentLength
            guard next <= directory.count else { throw ZipError.damaged }
            // ZIP64 values follow in a fixed order, only for the fields set to 0xFFFFFFFF.
            var cursor = extraStart
            while cursor + 4 <= extraEnd {
                let id = directory.u16(cursor)
                let fieldEnd = cursor + 4 + Int(directory.u16(cursor + 2))
                guard fieldEnd <= extraEnd else { throw ZipError.damaged }
                if id == 0x0001 {
                    var field = cursor + 4
                    func take() throws -> UInt64 {
                        guard field + 8 <= fieldEnd else { throw ZipError.damaged }
                        defer { field += 8 }
                        return directory.u64(field)
                    }
                    if uncompressed == 0xFFFF_FFFF { uncompressed = try take() }
                    if compressed == 0xFFFF_FFFF { compressed = try take() }
                    if headerOffset == 0xFFFF_FFFF { headerOffset = try take() }
                }
                cursor = fieldEnd
            }
            // Every header and its data come before the central directory.
            guard headerOffset <= start, compressed <= start else { throw ZipError.damaged }
            let name = String(decoding: directory.slice(nameStart, nameLength), as: UTF8.self)
            entries[name] = Entry(name: name, crc: crc, size: uncompressed, compressedSize: compressed,
                                  method: method, flags: flags, headerOffset: headerOffset)
            position = next
        }
    }
}
