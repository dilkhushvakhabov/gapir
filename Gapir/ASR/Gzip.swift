// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import zlib

/// gzip inflation with the system zlib. tinyasr ships its models as `.tzf.gz` but loads them
/// uncompressed, so the app inflates them once after download.
enum Gzip {
    enum GzipError: Error, LocalizedError, Equatable {
        case initializationFailed(code: Int32)
        case corrupted(code: Int32)
        case truncated
        case io(String)

        var errorDescription: String? {
            switch self {
            case .initializationFailed(let code):
                return String(localized: "Arxivni oçişni boşlab bölmadi (zlib \(Int(code)))")
            case .corrupted(let code):
                return String(localized: "Arxiv buzilgan (zlib \(Int(code)))")
            case .truncated:
                return String(localized: "Arxiv töliq emas")
            case .io(let reason):
                return String(localized: "Faylga yozib bölmadi: \(reason)")
            }
        }
    }

    private static let chunkSize = 256 * 1024

    /// True when the data starts with the gzip magic bytes.
    static func isGzipped(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1f && data[data.startIndex + 1] == 0x8b
    }

    static func isGzipped(fileAt url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 2) else { return false }
        return isGzipped(head)
    }

    /// Inflates a whole gzip stream held in memory.
    static func decompress(_ data: Data) throws -> Data {
        var output = Data()
        output.reserveCapacity(data.count * 2)
        try inflateStream(
            read: { offset, count in
                let lower = data.startIndex + offset
                let upper = min(lower + count, data.endIndex)
                return lower < upper ? data.subdata(in: lower..<upper) : Data()
            },
            write: { output.append($0) }
        )
        return output
    }

    /// Inflates a gzip file into `destination` without holding either in memory.
    /// `progress` gets the fraction of the compressed input consumed (0...1).
    static func decompress(fileAt source: URL, to destination: URL, progress: ((Double) -> Void)? = nil) throws {
        let manager = FileManager.default
        let total = ((try? manager.attributesOfItem(atPath: source.path))?[.size] as? NSNumber)?.doubleValue ?? 0
        let input: FileHandle
        do {
            input = try FileHandle(forReadingFrom: source)
        } catch {
            throw GzipError.io(error.localizedDescription)
        }
        defer { try? input.close() }

        // Write next to the destination and rename, so a half-written model is never picked up.
        let temporary = destination.appendingPathExtension("partial")
        try? manager.removeItem(at: temporary)
        guard manager.createFile(atPath: temporary.path, contents: nil) else {
            throw GzipError.io(temporary.path)
        }
        let output: FileHandle
        do {
            output = try FileHandle(forWritingTo: temporary)
        } catch {
            throw GzipError.io(error.localizedDescription)
        }

        var consumed = 0.0
        do {
            try inflateStream(
                read: { _, count in
                    let chunk = try input.read(upToCount: count) ?? Data()
                    consumed += Double(chunk.count)
                    if total > 0 { progress?(min(1, consumed / total)) }
                    return chunk
                },
                write: { try output.write(contentsOf: $0) }
            )
            try output.close()
            try? manager.removeItem(at: destination)
            try manager.moveItem(at: temporary, to: destination)
        } catch {
            try? output.close()
            try? manager.removeItem(at: temporary)
            if let gzipError = error as? GzipError { throw gzipError }
            throw GzipError.io(error.localizedDescription)
        }
    }

    /// The inflate loop both entry points share. `read(offset, count)` returns the next input
    /// bytes (empty at the end); `write` receives the inflated bytes in order.
    private static func inflateStream(
        read: (_ offset: Int, _ count: Int) throws -> Data,
        write: (Data) throws -> Void
    ) throws {
        var stream = z_stream()
        // 15 window bits + 32: zlib detects the gzip (or zlib) header itself.
        let status = inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw GzipError.initializationFailed(code: status) }
        defer { inflateEnd(&stream) }

        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var offset = 0
        var finished = false

        while !finished {
            let input = try read(offset, chunkSize)
            if input.isEmpty { throw GzipError.truncated }
            offset += input.count

            try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                // zlib does not write through next_in; the mutable pointer is only its C type.
                stream.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(raw.count)

                // Drain this input chunk: keep inflating while it fills the output buffer.
                repeat {
                    let code: Int32 = buffer.withUnsafeMutableBufferPointer { out in
                        stream.next_out = out.baseAddress
                        stream.avail_out = UInt32(out.count)
                        return inflate(&stream, Z_NO_FLUSH)
                    }
                    switch code {
                    case Z_OK, Z_STREAM_END, Z_BUF_ERROR:
                        break
                    default:
                        throw GzipError.corrupted(code: code)
                    }
                    let produced = chunkSize - Int(stream.avail_out)
                    if produced > 0 {
                        try write(Data(buffer[0..<produced]))
                    }
                    if code == Z_STREAM_END {
                        finished = true
                        break
                    }
                } while stream.avail_out == 0 || stream.avail_in > 0
            }
        }
    }
}
