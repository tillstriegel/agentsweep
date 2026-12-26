import Darwin
import Foundation

// getattrlistbulk returns a page of file metadata in one call. Large package stores
// have hundreds of thousands of entries. One stat call per file is expensive there.
enum Directory {
    enum Failure: Error { case unreadable, malformed }

    private static let common = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(
        ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME |
        ATTR_CMN_CHGTIME | ATTR_CMN_OWNERID | ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS | ATTR_CMN_FILEID
    )
    private static let file = attrgroup_t(ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH)

    static func read(_ fd: Int32, includingSpecial: Bool = false, visit: (String, stat) throws -> Void) throws {
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.commonattr = common
        request.fileattr = file
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 32_768, alignment: 8)
        defer { buffer.deallocate() }
        while true {
            try Task.checkCancellation()
            let count = getattrlistbulk(fd, &request, buffer.baseAddress!, buffer.count, 0)
            if count == 0 { return }
            if count < 0 { throw Failure.unreadable }
            var offset = 0
            for _ in 0..<count {
                var cursor = Record(data: UnsafeRawBufferPointer(rebasing: buffer[offset...]))
                let length = Int(try cursor.take(UInt32.self))
                guard length >= cursor.offset, length <= cursor.data.count else { throw Failure.malformed }
                cursor.data = UnsafeRawBufferPointer(rebasing: cursor.data[..<length])
                offset += length
                let returned = try cursor.take(attribute_set_t.self)
                guard returned.commonattr == common else { throw Failure.unreadable }

                // The kernel packs values in attribute-bit order, with only 4-byte alignment.
                let nameStart = cursor.offset
                let ref = try cursor.take(attrreference_t.self)
                var info = stat()
                info.st_dev = try cursor.take(dev_t.self)
                let type = try cursor.take(UInt32.self)
                guard includingSpecial || type == VREG.rawValue || type == VDIR.rawValue else { continue }
                info.st_mtimespec = try cursor.take(timespec.self)
                info.st_ctimespec = try cursor.take(timespec.self)
                info.st_uid = try cursor.take(uid_t.self)
                info.st_mode = mode_t(truncatingIfNeeded: try cursor.take(UInt32.self)) & 0o7777
                info.st_flags = try cursor.take(UInt32.self)
                info.st_ino = try cursor.take(ino_t.self)
                if type == VDIR.rawValue {
                    info.st_mode |= S_IFDIR
                } else if type == VREG.rawValue {
                    guard returned.fileattr == file else { throw Failure.unreadable }
                    info.st_mode |= S_IFREG
                    info.st_nlink = nlink_t(clamping: try cursor.take(UInt32.self))
                    info.st_blocks = try cursor.take(Int64.self) / 512
                    info.st_size = try cursor.take(Int64.self)
                } else if type == VLNK.rawValue {
                    info.st_mode |= S_IFLNK
                }
                let start = nameStart + Int(ref.attr_dataoffset)
                let end = start + Int(ref.attr_length)
                guard start >= cursor.offset, end > start + 1, end <= length, cursor.data[end - 1] == 0,
                      let name = String(bytes: cursor.data[start..<(end - 1)], encoding: .utf8),
                      name != ".", name != "..", !name.utf8.contains(47) else { throw Failure.malformed }
                try visit(name, info)
            }
        }
    }

    private struct Record {
        var data: UnsafeRawBufferPointer
        var offset = 0

        mutating func take<T: BitwiseCopyable>(_ type: T.Type) throws -> T {
            let size = MemoryLayout<T>.size
            guard offset + size <= data.count else { throw Failure.malformed }
            defer { offset += size }
            return data.loadUnaligned(fromByteOffset: offset, as: type)
        }
    }
}
