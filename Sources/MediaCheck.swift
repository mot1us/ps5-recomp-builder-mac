import Foundation
import CryptoKit

enum MediaCheck {
    static func validate(_ file: URL, for project: Project) throws {
        let v = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard v.isRegularFile == true, let size = v.fileSize, size > 0,
              project.extensions.contains(file.pathExtension.lowercased()) else { throw BuildError(project.inputHint) }
        if let title = project.nupTitle, let update = project.nupVersion {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: 176), data.count == 176,
                  data.prefix(4) == Data([78, 85, 80, 1]), data[128..<132] == Data([84, 79, 67, 1]) else {
                throw BuildError("This file does not have a recognized NUP header.")
            }
            func integer(_ d: Data, _ offset: Int, _ length: Int) -> UInt64 {
                (0..<length).reduce(UInt64(0)) { $0 | (UInt64(d[offset + $1]) << (8 * $1)) }
            }
            let count = Int(integer(data, 132, 4))
            guard (1...1024).contains(count) else { throw BuildError("Invalid NUP title table.") }
            var highest: (id: UInt64, version: Int)?
            for _ in 0..<count {
                guard let record = try handle.read(upToCount: 64), record.count == 64 else { throw BuildError("Incomplete NUP title table.") }
                let rev = Int(integer(record, 20, 4))
                if highest == nil || rev > highest!.version { highest = (integer(record, 0, 8), rev) }
            }
            guard highest?.id == UInt64(title, radix: 16), highest?.version == update else { throw BuildError(project.inputHint) }
        }
        if let expected = project.n64SHA1 {
            guard (4...(128 * 1024 * 1024)).contains(size) else { throw BuildError(project.inputHint) }
            var bytes = try Data(contentsOf: file)
            let header = Array(bytes.prefix(4))
            if header == [0x37, 0x80, 0x40, 0x12], size % 2 == 0 {
                bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                    for i in stride(from: 0, to: size, by: 2) { raw.swapAt(i, i + 1) }
                }
            } else if header == [0x40, 0x12, 0x37, 0x80], size % 4 == 0 {
                bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                    for i in stride(from: 0, to: size, by: 4) { raw.swapAt(i, i + 3); raw.swapAt(i + 1, i + 2) }
                }
            } else if header != [0x80, 0x37, 0x12, 0x40] { throw BuildError(project.inputHint) }
            let actual = Insecure.SHA1.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard actual == expected else { throw BuildError("The selected ROM does not match this project's game and revision.") }
        }
    }
}
