import CoreTransferable
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct PickedMedia: Transferable {
    let handle: FileHandle
    let size: Int
    let mimeType: String?

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { try PickedMedia(url: $0.file) }
        FileRepresentation(importedContentType: .movie) { try PickedMedia(url: $0.file) }
    }

    init(url: URL) throws {
        // Open while the provider URL is valid. The descriptor survives removal of the temporary path.
        let file = try FileHandle(forReadingFrom: url)
        let length = try file.seekToEnd()
        guard length > 0 else { throw BridgeControllerError.mediaDataUnavailable }
        try file.seek(toOffset: 0)
        handle = file
        size = Int(length)
        mimeType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
    }
}

@MainActor
final class BridgeController: ObservableObject {
    @Published var isPhotoPickerPresented = false
    @Published var pendingShare: ShareItem?
    @Published var pendingClipboardText: String?
    @Published var errorMessage: String?

    weak var webView: WKWebView?

    private let temporaryDirectory: URL

    init(temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.temporaryDirectory = temporaryDirectory
    }

    func process(_ body: Any) throws {
        switch try BridgeMessage.decode(body) {
        case .pickImage:
            isPhotoPickerPresented = true
        case let .share(payload):
            let data = try payload.decodedData()
            let url = temporaryDirectory.appendingPathComponent(payload.safeFilename)
            try data.write(to: url, options: .atomic)
            pendingShare = ShareItem(url: url)
            // Export/share is the peak completion moment — gate StoreKit there.
            ReviewPromptPolicy().noteSuccessAndRequestIfAppropriate()
        case let .copyText(text):
            pendingClipboardText = text
        }
    }

    private var importing = false
    private var pendingMedia: PhotosPickerItem?

    func importMedia(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        pendingMedia = item
        guard !importing else { return }
        importing = true
        defer { importing = false }
        while let next = pendingMedia {
            pendingMedia = nil
            await loadMedia(next)
        }
    }

    private func loadMedia(_ item: PhotosPickerItem) async {
        do {
            guard let media = try await item.loadTransferable(type: PickedMedia.self) else {
                throw BridgeControllerError.mediaDataUnavailable
            }
            defer { try? media.handle.close() }
            let declared = item.supportedContentTypes.compactMap(\.preferredMIMEType).first
            try await sendMedia(media, fallback: declared)
        } catch {
            errorMessage = "Could not load that photo or video."
        }
    }

    func sendMedia(_ media: PickedMedia, fallback: String?) async throws {
        guard let webView else { throw BridgeControllerError.webViewUnavailable }
        var offset = 0
        var mimeType = media.mimeType ?? fallback ?? "image/jpeg"
        do {
            while offset < media.size {
                let count = min(256 * 1_024, media.size - offset)
                guard let data = try media.handle.read(upToCount: count), !data.isEmpty else {
                    throw BridgeControllerError.mediaDataUnavailable
                }
                if offset == 0 {
                    mimeType = Self.sniffedMIMEType(for: data) ?? mimeType
                    guard Self.isSupportedImportMIMEType(mimeType) else {
                        throw BridgeControllerError.unsupportedMediaType
                    }
                }
                // WKWebView accepts strings as arguments. Map each byte to one JS code unit.
                let chunk = String(decoding: data.map { UInt16($0) }, as: UTF16.self)
                _ = try await webView.callAsyncJavaScript(
                    "return window.jankifyReceiveChunk(chunk, mimeType, offset, total)",
                    arguments: ["chunk": chunk, "mimeType": mimeType, "offset": offset, "total": media.size],
                    in: nil,
                    contentWorld: .page
                )
                offset += data.count
            }
        } catch {
            _ = try? await webView.callAsyncJavaScript(
                "window.jankifyReceiveChunk(null)", arguments: [:], in: nil, contentWorld: .page
            )
            throw error
        }
    }

    static func isSupportedImportMIMEType(_ mimeType: String) -> Bool {
        mimeType.hasPrefix("image/") || mimeType.hasPrefix("video/")
    }

    static func sniffedMIMEType(for data: Data) -> String? {
        ImageMIMETypeSniffer.mimeType(for: data)
    }

    func report(_ error: Error) {
        #if DEBUG
        print("Jankify bridge error: \(error)")
        #endif
        errorMessage = "That action could not be completed."
    }
}

enum BridgeControllerError: Error {
    case mediaDataUnavailable
    case unsupportedMediaType
    case webViewUnavailable
}

enum ImageMIMETypeSniffer {
    static func mimeType(for data: Data) -> String? {
        if data.starts(with: [0x47, 0x49, 0x46, 0x38, 0x39, 0x61])
            || data.starts(with: [0x47, 0x49, 0x46, 0x38, 0x37, 0x61]) {
            return "image/gif"
        }

        if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return "image/png"
        }

        if data.starts(with: [0xFF, 0xD8, 0xFF]) {
            return "image/jpeg"
        }

        return nil
    }
}
