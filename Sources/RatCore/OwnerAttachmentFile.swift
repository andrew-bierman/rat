#if os(macOS)
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum OwnerAttachmentFile {
    public enum Mode: Sendable {
        case reference, context, image

        public var extensions: [String] {
            switch self {
            case .reference: Mode.context.extensions + ["pdf"]
            case .context: ["txt", "md", "csv", "json", "log"]
            case .image: ["png", "jpg", "jpeg"]
            }
        }
    }

    public static func load(_ url: URL, mode: Mode) throws -> OwnerAttachment {
        guard url.isFileURL, url.host(percentEncoded: false).map({ $0.isEmpty }) != false else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        guard mode.extensions.contains(ext) else { throw CocoaError(.fileReadUnknown) }
        let limit: Int
        switch mode {
        case .reference:
            limit = 16 * 1024 * 1024
        case .context:
            limit = 64 * 1024
        case .image:
            limit = 1024 * 1024
        }

        let parentPath = url.deletingLastPathComponent().path
        guard let canonicalParent = realpath(parentPath, nil) else { throw CocoaError(.fileReadNoPermission) }
        defer { free(canonicalParent) }
        // Foundation can rewrite /private/tmp to /tmp when resolving a URL.
        // The descriptor open below requires the actual symlink-free spelling.
        let parent = URL(fileURLWithPath: String(cString: canonicalParent), isDirectory: true)
        let selected = parent.appendingPathComponent(name, isDirectory: false)
        let path = selected.path
        guard selected.absoluteString.utf8.count <= 4096,
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0 == "\\" }) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        // O_EVTONLY obtains metadata for a reference without reading its bytes.
        let flags = mode == .reference ? O_EVTONLY : O_RDONLY
        let fd = Darwin.open(path, flags | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0, info.st_size <= limit else {
            throw CocoaError(.fileReadTooLarge)
        }
        if mode == .reference {
            return .fileReference(uri: selected.absoluteString, name: name, size: UInt64(info.st_size))
        }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        if mode == .context {
            guard let text = String(data: data, encoding: .utf8),
                  !text.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0) && !["\t", "\r", "\n"].contains($0)
                  }) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            return .embeddedText(uri: selected.absoluteString, text: text)
        }
        let mime = ext == "png" ? "image/png" : "image/jpeg"
        guard OwnerInlineImage.decode(data: data, mimeType: mime) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return .image(data: data.base64EncodedString(), mimeType: mime)
    }
}

public enum OwnerInlineImage {
    public static func decode(base64: String, mimeType: String) -> CGImage? {
        guard base64.utf8.count <= 1_398_104, let bytes = Data(base64Encoded: base64) else { return nil }
        return decode(data: bytes, mimeType: mimeType)
    }

    static func decode(data: Data, mimeType: String) -> CGImage? {
        let type: UTType
        switch mimeType {
        case "image/png": type = .png
        case "image/jpeg": type = .jpeg
        default: return nil
        }
        guard !data.isEmpty, data.count <= 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == type.identifier,
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...4096).contains(width), (1...4096).contains(height) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1440
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
#endif
