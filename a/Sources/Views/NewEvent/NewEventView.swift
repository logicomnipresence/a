import AVFoundation
import CoreTransferable
import Foundation
import ImageIO
import NostrKit
import PhotosUI
import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers

struct ComposerTransferredFile: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { receivedFile in
            try ComposerAttachmentFileStore.copyIntoWorkspace(receivedFile.file)
        }
    }
}

enum ComposerAttachmentFileStore {
    private static var directory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("a-composer-attachments", isDirectory: true)
    }

    static func copyIntoWorkspace(_ sourceURL: URL) throws -> ComposerTransferredFile {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destinationURL = uniqueURL(for: sourceURL.lastPathComponent)
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        return ComposerTransferredFile(url: destinationURL)
    }

    static func copySecurityScopedFile(_ sourceURL: URL) throws -> URL {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        return try copyIntoWorkspace(sourceURL).url
    }

    static func outputURL(fileName: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return uniqueURL(for: fileName)
    }

    static func remove(_ url: URL) {
        guard url.path.hasPrefix(directory.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func uniqueURL(for fileName: String) -> URL {
        let sourceName = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = sourceName.isEmpty ? "attachment" : sourceName
        let extensionName = URL(fileURLWithPath: safeName).pathExtension
        let stem = URL(fileURLWithPath: safeName).deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let uniqueName = "\(stem)-\(UUID().uuidString)"
        return extensionName.isEmpty
            ? directory.appendingPathComponent(uniqueName)
            : directory.appendingPathComponent(uniqueName).appendingPathExtension(extensionName)
    }
}

struct ComposerAttachment: Identifiable, Sendable {
    let id: UUID
    let sourceURL: URL
    let fileName: String
    let contentTypeIdentifier: String
    let kind: MediaUploadContentKind
    let byteCount: Int64
    let thumbnailData: Data?
    var includesCaptureLocation: Bool
    var uploadResult: FileCloudUploadResult?

    init(
        sourceURL: URL,
        suggestedContentType: UTType? = nil,
        includesCaptureLocation: Bool = false
    ) throws {
        let values = try sourceURL.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        let contentType = suggestedContentType
            ?? values.contentType
            ?? UTType(filenameExtension: sourceURL.pathExtension)
            ?? .data
        let kind = Self.kind(for: contentType)
        let byteCount = Int64(values.fileSize ?? 0)
        let maximumByteCount = MediaUploadPolicy.maximumSourceByteCount(for: kind)

        guard byteCount > 0 else {
            throw ComposerAttachmentError.emptyFile(sourceURL.lastPathComponent)
        }
        guard byteCount <= maximumByteCount else {
            throw ComposerAttachmentError.sourceTooLarge(
                sourceURL.lastPathComponent,
                maximumByteCount
            )
        }

        id = UUID()
        self.sourceURL = sourceURL
        fileName = sourceURL.lastPathComponent
        contentTypeIdentifier = contentType.identifier
        self.kind = kind
        self.byteCount = byteCount
        thumbnailData = kind == .image ? Self.thumbnailData(for: sourceURL) : nil
        self.includesCaptureLocation = includesCaptureLocation
        uploadResult = nil
    }

    var contentType: UTType {
        UTType(contentTypeIdentifier) ?? .data
    }

    var mimeType: String {
        contentType.preferredMIMEType ?? "application/octet-stream"
    }

    var kindLabel: String {
        switch kind {
        case .image: return "Photo"
        case .video: return "Video"
        case .audio: return "Audio"
        case .file: return "File"
        }
    }

    var systemImage: String {
        switch kind {
        case .image: return "photo"
        case .video: return "video.fill"
        case .audio: return "waveform"
        case .file: return "doc.fill"
        }
    }

    private static func kind(for type: UTType) -> MediaUploadContentKind {
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        return .file
    }

    private static func thumbnailData(for url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 320,
                ] as CFDictionary
            )
        else {
            return nil
        }

        return UIImage(cgImage: image).jpegData(compressionQuality: 0.78)
    }
}

struct PreparedComposerAttachment: Sendable {
    let uploadFile: FileCloudUploadFile
    let disposableURL: URL?
}

enum ComposerAttachmentError: LocalizedError {
    case emptyFile(String)
    case sourceTooLarge(String, Int64)
    case preparedFileTooLarge(String, Int64)
    case incompatibleSelection
    case providerDoesNotSupport(String, String)
    case couldNotPrepare(String)

    var errorDescription: String? {
        switch self {
        case .emptyFile(let fileName):
            return "\(fileName) is empty."
        case .sourceTooLarge(let fileName, let maximumByteCount):
            return "\(fileName) exceeds the \(Self.byteCount(maximumByteCount)) selection limit."
        case .preparedFileTooLarge(let fileName, let maximumByteCount):
            return "\(fileName) could not be reduced below \(Self.byteCount(maximumByteCount))."
        case .incompatibleSelection:
            return "Add up to four photos, or one video, audio item, or file."
        case .providerDoesNotSupport(let provider, let kind):
            return "\(provider) does not advertise support for this \(kind.lowercased())."
        case .couldNotPrepare(let fileName):
            return "\(fileName) could not be prepared for upload."
        }
    }

    private static func byteCount(_ byteCount: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
    }
}

private struct ComposerAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

enum ComposerAttachmentProcessor {
    static func prepare(
        _ attachment: ComposerAttachment,
        fullQuality: Bool,
        maximumByteCount: Int64 = MediaUploadPolicy.maximumUploadByteCount,
        optimizedImageLongEdge: Int = MediaUploadPolicy.optimizedImageLongEdge
    ) async throws -> PreparedComposerAttachment {
        switch attachment.kind {
        case .image:
            return try await Task.detached(priority: .userInitiated) {
                try prepareImage(
                    attachment,
                    fullQuality: fullQuality,
                    maximumByteCount: maximumByteCount,
                    optimizedImageLongEdge: optimizedImageLongEdge
                )
            }.value
        case .video:
            return try await prepareVideo(
                attachment,
                fullQuality: fullQuality,
                maximumByteCount: maximumByteCount
            )
        case .audio, .file:
            guard attachment.byteCount <= maximumByteCount else {
                throw ComposerAttachmentError.preparedFileTooLarge(
                    attachment.fileName,
                    maximumByteCount
                )
            }
            return PreparedComposerAttachment(
                uploadFile: uploadFile(for: attachment, at: attachment.sourceURL),
                disposableURL: nil
            )
        }
    }

    private static func prepareImage(
        _ attachment: ComposerAttachment,
        fullQuality: Bool,
        maximumByteCount: Int64,
        optimizedImageLongEdge: Int
    ) throws -> PreparedComposerAttachment {
        guard let source = CGImageSourceCreateWithURL(attachment.sourceURL as CFURL, nil) else {
            guard attachment.byteCount <= maximumByteCount else {
                throw ComposerAttachmentError.preparedFileTooLarge(
                    attachment.fileName,
                    maximumByteCount
                )
            }
            return PreparedComposerAttachment(
                uploadFile: uploadFile(for: attachment, at: attachment.sourceURL),
                disposableURL: nil
            )
        }

        let frameCount = CGImageSourceGetCount(source)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let longEdge = max(width, height)
        let extensionName = attachment.sourceURL.pathExtension.lowercased()
        let shouldOptimize = !fullQuality
            && frameCount == 1
            && (longEdge > optimizedImageLongEdge
                || attachment.byteCount > maximumByteCount / 2
                || ["heic", "heif", "tif", "tiff"].contains(extensionName))

        if shouldOptimize {
            return try optimizedImage(
                attachment,
                source: source,
                properties: properties,
                maximumByteCount: maximumByteCount,
                optimizedImageLongEdge: optimizedImageLongEdge
            )
        }

        if frameCount > 1, attachment.byteCount > maximumByteCount {
            throw ComposerAttachmentError.preparedFileTooLarge(
                attachment.fileName,
                maximumByteCount
            )
        }

        if attachment.includesCaptureLocation {
            guard attachment.byteCount <= maximumByteCount else {
                throw ComposerAttachmentError.preparedFileTooLarge(
                    attachment.fileName,
                    maximumByteCount
                )
            }
            return PreparedComposerAttachment(
                uploadFile: uploadFile(
                    for: attachment,
                    at: attachment.sourceURL,
                    dimensions: dimensions(width: width, height: height)
                ),
                disposableURL: nil
            )
        }

        guard let sourceType = CGImageSourceGetType(source) else {
            throw ComposerAttachmentError.couldNotPrepare(attachment.fileName)
        }
        let outputURL = try ComposerAttachmentFileStore.outputURL(fileName: attachment.fileName)
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            sourceType,
            frameCount,
            nil
        ) else {
            throw ComposerAttachmentError.couldNotPrepare(attachment.fileName)
        }

        let copied = CGImageDestinationCopyImageSource(
            destination,
            source,
            [kCGImageMetadataShouldExcludeGPS: true] as CFDictionary,
            nil
        )
        guard copied else {
            ComposerAttachmentFileStore.remove(outputURL)
            throw ComposerAttachmentError.couldNotPrepare(attachment.fileName)
        }

        let outputByteCount = try byteCount(of: outputURL)
        guard outputByteCount <= maximumByteCount else {
            ComposerAttachmentFileStore.remove(outputURL)
            throw ComposerAttachmentError.preparedFileTooLarge(
                attachment.fileName,
                maximumByteCount
            )
        }

        return PreparedComposerAttachment(
            uploadFile: uploadFile(
                for: attachment,
                at: outputURL,
                byteCount: outputByteCount,
                dimensions: dimensions(width: width, height: height)
            ),
            disposableURL: outputURL
        )
    }

    private static func optimizedImage(
        _ attachment: ComposerAttachment,
        source: CGImageSource,
        properties: [CFString: Any]?,
        maximumByteCount: Int64,
        optimizedImageLongEdge: Int
    ) throws -> PreparedComposerAttachment {
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: optimizedImageLongEdge,
            ] as CFDictionary
        ) else {
            throw ComposerAttachmentError.couldNotPrepare(attachment.fileName)
        }

        let hasAlpha = image.alphaInfo == .first
            || image.alphaInfo == .last
            || image.alphaInfo == .premultipliedFirst
            || image.alphaInfo == .premultipliedLast
        let outputType = hasAlpha ? UTType.png : UTType.jpeg
        let outputName = URL(fileURLWithPath: attachment.fileName)
            .deletingPathExtension()
            .lastPathComponent
            + "."
            + (outputType.preferredFilenameExtension ?? "jpg")
        let outputURL = try ComposerAttachmentFileStore.outputURL(fileName: outputName)
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            outputType.identifier as CFString,
            1,
            nil
        ) else {
            throw ComposerAttachmentError.couldNotPrepare(attachment.fileName)
        }

        var outputProperties: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        if !hasAlpha {
            outputProperties[kCGImageDestinationLossyCompressionQuality] = 0.84
        }
        if attachment.includesCaptureLocation,
            let gps = properties?[kCGImagePropertyGPSDictionary]
        {
            outputProperties[kCGImagePropertyGPSDictionary] = gps
        }

        CGImageDestinationAddImage(destination, image, outputProperties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            ComposerAttachmentFileStore.remove(outputURL)
            throw ComposerAttachmentError.couldNotPrepare(attachment.fileName)
        }

        let outputByteCount = try byteCount(of: outputURL)
        guard outputByteCount <= maximumByteCount else {
            ComposerAttachmentFileStore.remove(outputURL)
            throw ComposerAttachmentError.preparedFileTooLarge(
                attachment.fileName,
                maximumByteCount
            )
        }

        return PreparedComposerAttachment(
            uploadFile: FileCloudUploadFile(
                fileURL: outputURL,
                fileName: outputURL.lastPathComponent,
                mimeType: outputType.preferredMIMEType ?? "image/jpeg",
                byteCount: outputByteCount,
                metadataTags: [["dim", "\(image.width)x\(image.height)"]]
            ),
            disposableURL: outputURL
        )
    }

    private static func prepareVideo(
        _ attachment: ComposerAttachment,
        fullQuality: Bool,
        maximumByteCount: Int64
    ) async throws -> PreparedComposerAttachment {
        if fullQuality, attachment.byteCount > maximumByteCount {
            throw ComposerAttachmentError.preparedFileTooLarge(
                attachment.fileName,
                maximumByteCount
            )
        }
        if fullQuality, attachment.includesCaptureLocation {
            return PreparedComposerAttachment(
                uploadFile: uploadFile(for: attachment, at: attachment.sourceURL),
                disposableURL: nil
            )
        }

        let asset = AVURLAsset(url: attachment.sourceURL)
        let requiresCompression = attachment.byteCount > maximumByteCount
        var presets: [String]

        if requiresCompression {
            let ratio = Double(maximumByteCount) / Double(max(attachment.byteCount, 1))
            presets = ratio > 0.35
                ? [AVAssetExportPresetMediumQuality, AVAssetExportPresetLowQuality]
                : [AVAssetExportPresetLowQuality]
        } else {
            presets = [AVAssetExportPresetPassthrough]
        }
        let dimensionTag = try await videoDimensionTag(for: asset)
        var lastOutputURL: URL?

        for preset in presets {
            if let lastOutputURL {
                ComposerAttachmentFileStore.remove(lastOutputURL)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: preset) else {
                continue
            }
            let outputType: AVFileType = exporter.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
            let outputExtension = UTType(outputType.rawValue)?.preferredFilenameExtension
                ?? (outputType == .mp4 ? "mp4" : "mov")
            let outputName = URL(fileURLWithPath: attachment.fileName)
                .deletingPathExtension()
                .lastPathComponent + "." + outputExtension
            let outputURL = try ComposerAttachmentFileStore.outputURL(fileName: outputName)
            lastOutputURL = outputURL

            if !attachment.includesCaptureLocation {
                exporter.metadataItemFilter = .forSharing()
            }
            exporter.fileLengthLimit = maximumByteCount
            exporter.canPerformMultiplePassesOverSourceMediaData = false

            do {
                try await exporter.export(to: outputURL, as: outputType)
            } catch {
                ComposerAttachmentFileStore.remove(outputURL)
                continue
            }

            let outputByteCount = try byteCount(of: outputURL)
            if outputByteCount <= maximumByteCount {
                return PreparedComposerAttachment(
                    uploadFile: FileCloudUploadFile(
                        fileURL: outputURL,
                        fileName: outputURL.lastPathComponent,
                        mimeType: UTType(outputType.rawValue)?.preferredMIMEType ?? "video/mp4",
                        byteCount: outputByteCount,
                        metadataTags: dimensionTag.map { [$0] } ?? []
                    ),
                    disposableURL: outputURL
                )
            }
        }

        if let lastOutputURL {
            ComposerAttachmentFileStore.remove(lastOutputURL)
        }
        throw ComposerAttachmentError.preparedFileTooLarge(
            attachment.fileName,
            maximumByteCount
        )
    }

    private static func videoDimensionTag(for asset: AVAsset) async throws -> [String]? {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let renderedSize = naturalSize.applying(transform)
        let width = Int(abs(renderedSize.width).rounded())
        let height = Int(abs(renderedSize.height).rounded())
        guard width > 0, height > 0 else { return nil }
        return ["dim", "\(width)x\(height)"]
    }

    private static func uploadFile(
        for attachment: ComposerAttachment,
        at url: URL,
        byteCount: Int64? = nil,
        dimensions: String? = nil
    ) -> FileCloudUploadFile {
        FileCloudUploadFile(
            fileURL: url,
            fileName: url.lastPathComponent,
            mimeType: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                ?? attachment.mimeType,
            byteCount: byteCount ?? attachment.byteCount,
            metadataTags: dimensions.map { [["dim", $0]] } ?? []
        )
    }

    private static func dimensions(width: Int, height: Int) -> String? {
        guard width > 0, height > 0 else { return nil }
        return "\(width)x\(height)"
    }

    private static func byteCount(of url: URL) throws -> Int64 {
        Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
    }
}

struct QuoteComposerContext: Identifiable, Hashable {
    let event: EventViewModel
    let authorDisplayName: String
    let authorAvatarURL: URL?

    var id: String { event.id }

    var target: NIP18.QuoteTarget {
        NIP18.QuoteTarget(
            eventID: event.id,
            publicKey: event.pubkey,
            eventKind: event.kind,
            relayHint: event.threadTarget.focused.primaryRelayHint
        )
    }

    var reference: NostrEventReference {
        NostrEventReference(
            id: event.id,
            relayHints: event.threadTarget.focused.primaryRelayHint.map { [$0] } ?? [],
            kind: event.kind,
            publicKey: event.pubkey
        )
    }
}

enum ComposerRelaySelection {
    static func urls(from addresses: Set<String>) -> [URL] {
        addresses.compactMap(URL.init(string:))
    }
}

struct NewEventView: View {
    let quoteContext: QuoteComposerContext?

    @State private var selectedPostingOptions: Set<String> = []
    @State private var selectedUploadProviderID = ""
    @State private var newEvent = ""
    @State private var contentWarning: ComposerContentWarning = .none

    private var includeSensitiveContent: Bool { contentWarning.isSensitive }
    private var sensitiveContentReason: String { contentWarning.reason }
    @State private var isPosting = false
    @State private var isImportingAttachments = false
    @State private var isPhotoPickerPresented = false
    @State private var isFileImporterPresented = false
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var attachments: [ComposerAttachment] = []
    @State private var postingStatus: String?
    @State private var composerAlert: ComposerAlert?
    @State private var composerSelection = NSRange(location: 0, length: 0)
    @State private var activeMentionQuery: ComposerMentionQuery?
    @State private var mentionSuggestions: [ProfileSearchProfile] = []
    @State private var isSearchingMentionProfiles = false
    @State private var mentionSearchTask: Task<Void, Never>?
    @State private var mentionSearchRequest: ProfileSearchRequest?
    @State private var mentionNIP05Task: Task<Void, Never>?
    @State private var mentionSearchGeneration = UUID()

    // TOOLBAR STATE
    @StateObject var toolbarState = ToolbarState()
    @ObservedObject private var fileCloudProviders = FileCloudProviderStore.shared
    @Environment(\.presentationMode) var presentationMode
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var coordinator: Coordinator
    @EnvironmentObject var keyManager: KeyManager
    @EnvironmentObject private var nostrData: NostrData
    @EnvironmentObject private var contentSafety: ContentSafetyStore
    @Query(sort: \RUserProfile.createdAt, order: .reverse) private var userProfiles: [RUserProfile]
    @Query private var contactLists: [RContactList]

    init(quoteContext: QuoteComposerContext? = nil) {
        self.quoteContext = quoteContext
    }

    var body: some View {
        VStack {
            HStack {
                Button {
                    cancelComposer()
                } label: {
                    Text("Cancel")
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    Task {
                        await postEvent()
                    }
                } label: {
                    ZStack {
                        Text("Post")
                            .opacity(isPosting ? 0 : 1)

                        if isPosting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Color(uiColor: .systemBackground))
                        }
                    }
                }
                .buttonStyle(ComposerPostButtonStyle())
                .disabled(!canPost || isPosting)
            }
            ScrollView {
                HStack(alignment: .top) {
                    AvatarView(
                        publicKey: composerPublicKey,
                        url: composerAvatarURL,
                        size: 70
                    )
                    VStack(alignment: .leading, spacing: 10) {
                        NostrComposerInput(
                            text: $newEvent,
                            selection: $composerSelection,
                            activeMentionQuery: $activeMentionQuery,
                            placeholder: quoteContext == nil ? "Share something" : "Add a comment"
                        )

                        if activeMentionQuery != nil,
                            !mentionSuggestions.isEmpty || isSearchingMentionProfiles
                        {
                            ComposerMentionSuggestionList(
                                profiles: mentionSuggestions,
                                isSearching: isSearchingMentionProfiles,
                                onSelect: insertMention
                            )
                        }

                        ComposerMentionPreviewList(
                            publicKeys: detectedMentionPublicKeys,
                            profile: profile
                        )

                        if let quoteContext {
                            ComposerQuotePreview(context: quoteContext)
                        }

                        if !attachments.isEmpty {
                            ComposerAttachmentStrip(
                                attachments: $attachments,
                                isInteractionDisabled: isPosting,
                                onRemove: removeAttachment
                            )
                        }
                    }
                }
            }
            Spacer()

            HStack(spacing: 12) {
                attachmentMenu

                if isImportingAttachments {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Importing attachments")
                } else if let postingStatus {
                    Text(postingStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if !attachments.isEmpty {
                    Text(selectedUploadProvider?.title ?? "Choose an upload service")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }

            PostingOn(
                selectedOptions: $selectedPostingOptions,
                contentWarning: $contentWarning
            )
            .disabled(isPosting)
            if let publicKey = keyManager.selectedPublicKeyHex, !contentSafety.canPublish(as: publicKey) {
                Label(AppPublicationError.accountRestricted.localizedDescription, systemImage: "hand.raised")
                    .font(.footnote)
            }
        }
        .padding()
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $photoPickerItems,
            maxSelectionCount: maximumPhotoPickerSelectionCount,
            matching: .any(of: [.images, .videos]),
            preferredItemEncoding: .current
        )
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.data, .audio],
            allowsMultipleSelection: false,
            onCompletion: importFile
        )
        .onChange(of: photoPickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                await importPhotoPickerItems(items)
            }
        }
        .onChange(of: activeMentionQuery) { _, _ in
            scheduleMentionSearch()
        }
        .onAppear {
            if selectedUploadProviderID.isEmpty {
                selectedUploadProviderID = fileCloudProviders.selectedProviderID
            }
        }
        .onDisappear {
            mentionSearchTask?.cancel()
            mentionSearchRequest?.cancel()
            mentionNIP05Task?.cancel()
            cleanupAttachments()
        }
        .interactiveDismissDisabled(isPosting || isImportingAttachments)
        .alert(item: $composerAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
        }
    }

    private var trimmedEventContent: String {
        newEvent.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasPostContent: Bool {
        !trimmedEventContent.isEmpty || !attachments.isEmpty || quoteContext != nil
    }

    private var canPost: Bool {
        hasPostContent && contentWarning.isPublishable
            && (keyManager.selectedPublicKeyHex.map { contentSafety.canPublish(as: $0) } ?? true)
            && !selectedRelayURLs().isEmpty
    }

    private var selectedUploadProvider: FileCloudProvider? {
        fileCloudProviders.enabledProviders.first { $0.id == selectedUploadProviderID }
            ?? fileCloudProviders.selectedProvider
    }

    private var maximumPhotoPickerSelectionCount: Int {
        if attachments.isEmpty {
            return MediaUploadPolicy.maximumImageCount
        }
        guard attachments.allSatisfy({ $0.kind == .image }) else { return 1 }
        return max(1, MediaUploadPolicy.maximumImageCount - attachments.count)
    }

    private var attachmentMenu: some View {
        Menu {
            Button {
                isPhotoPickerPresented = true
            } label: {
                Label("Photo or Video", systemImage: "photo.on.rectangle")
            }
            .disabled(!canPresentPhotoPicker)

            Button {
                isFileImporterPresented = true
            } label: {
                Label("File", systemImage: "doc")
            }
            .disabled(!attachments.isEmpty)

            if !fileCloudProviders.enabledProviders.isEmpty {
                Divider()

                Picker("Upload Service", selection: $selectedUploadProviderID) {
                    ForEach(fileCloudProviders.enabledProviders) { provider in
                        Text(provider.title).tag(provider.id)
                    }
                }
            }
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isPosting || isImportingAttachments)
        .accessibilityLabel("Add Attachment")
    }

    private var canPresentPhotoPicker: Bool {
        attachments.isEmpty
            || (attachments.allSatisfy { $0.kind == .image }
                && attachments.count < MediaUploadPolicy.maximumImageCount)
    }

    private var detectedMentionPublicKeys: [String] {
        NostrInlineText.profileMentionPublicKeys(in: newEvent)
    }

    private var followingPublicKeys: Set<String> {
        guard let selectedPublicKeyHex else { return [] }
        return Set(
            contactLists
                .first(where: { $0.publicKey == selectedPublicKeyHex })?
                .following
                .map(\.publicKey) ?? []
        )
    }

    private func scheduleMentionSearch() {
        mentionSearchTask?.cancel()
        mentionSearchRequest?.cancel()
        mentionNIP05Task?.cancel()
        mentionSearchRequest = nil

        let generation = UUID()
        mentionSearchGeneration = generation

        guard let activeMentionQuery else {
            mentionSuggestions = []
            isSearchingMentionProfiles = false
            return
        }

        let query = ProfileSearchText.normalizedQuery(activeMentionQuery.query)
        mentionSuggestions = cachedMentionSuggestions(query: query)
        isSearchingMentionProfiles = query.count >= 2 && nostrData.isNetworkEnabled

        guard query.count >= 2 else { return }

        mentionSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard mentionSearchGeneration == generation else { return }
                let repository = NostrProfileSearchRepository(nostrData: nostrData)
                mentionSearchRequest = repository.search(
                    mode: .text(query),
                    limit: 12
                ) { profiles in
                    Task { @MainActor in
                        guard mentionSearchGeneration == generation else { return }
                        mergeMentionSuggestions(profiles, query: query)
                        mentionSearchRequest = nil
                        isSearchingMentionProfiles = false
                    }
                }
            }
        }

        guard NIP05.parse(query) != nil else { return }
        mentionNIP05Task = Task {
            guard let profile = await ProfileSearchText.resolvedNIP05Profile(for: query),
                !Task.isCancelled
            else {
                return
            }

            await MainActor.run {
                guard mentionSearchGeneration == generation else { return }
                mergeMentionSuggestions([profile], query: query)
            }
        }
    }

    private func cachedMentionSuggestions(query: String) -> [ProfileSearchProfile] {
        let followedPublicKeys = followingPublicKeys
        let recentLimit = query.isEmpty ? 160 : 2_000
        var profilesByPublicKey: [String: ProfileSearchProfile] = [:]

        for cachedProfile in userProfiles.prefix(recentLimit) {
            guard let profile = ProfileSearchProfile(cachedProfile: cachedProfile) else { continue }
            profilesByPublicKey[profile.publicKey] = profile
        }

        for cachedProfile in userProfiles where followedPublicKeys.contains(cachedProfile.publicKey) {
            guard let profile = ProfileSearchProfile(cachedProfile: cachedProfile) else { continue }
            profilesByPublicKey[profile.publicKey] = profile
        }

        return rankedMentionSuggestions(
            Array(profilesByPublicKey.values),
            query: query,
            followedPublicKeys: followedPublicKeys
        )
    }

    private func mergeMentionSuggestions(
        _ incoming: [ProfileSearchProfile],
        query: String
    ) {
        var profilesByPublicKey = Dictionary(
            uniqueKeysWithValues: mentionSuggestions.map { ($0.publicKey, $0) }
        )

        for profile in incoming {
            if let existing = profilesByPublicKey[profile.publicKey],
                existing.createdAt > profile.createdAt
            {
                continue
            }
            profilesByPublicKey[profile.publicKey] = profile
        }

        mentionSuggestions = rankedMentionSuggestions(
            Array(profilesByPublicKey.values),
            query: query,
            followedPublicKeys: followingPublicKeys
        )
    }

    private func rankedMentionSuggestions(
        _ profiles: [ProfileSearchProfile],
        query: String,
        followedPublicKeys: Set<String>
    ) -> [ProfileSearchProfile] {
        let scoredProfiles = profiles.compactMap { profile -> (ProfileSearchProfile, Int)? in
            guard profile.hasMetadata,
                query.isEmpty || profile.matches(text: query)
            else {
                return nil
            }

            return (
                profile,
                mentionSuggestionScore(
                    profile,
                    query: query,
                    followedPublicKeys: followedPublicKeys
                )
            )
        }

        return Array(
            scoredProfiles
                .sorted { lhs, rhs in
                    if lhs.1 == rhs.1 {
                        return lhs.0.name.localizedCaseInsensitiveCompare(rhs.0.name)
                            == .orderedAscending
                    }
                    return lhs.1 > rhs.1
                }
                .prefix(8)
                .map(\.0)
        )
    }

    private func mentionSuggestionScore(
        _ profile: ProfileSearchProfile,
        query: String,
        followedPublicKeys: Set<String>
    ) -> Int {
        var score = followedPublicKeys.contains(profile.publicKey) ? 80 : 0
        let name = profile.name.lowercased()
        let nip05 = profile.nip05.lowercased()

        if !query.isEmpty {
            if name == query { score += 160 }
            else if name.hasPrefix(query) { score += 120 }
            else if name.contains(query) { score += 80 }

            if nip05 == query { score += 180 }
            else if nip05.hasPrefix(query) { score += 130 }
            else if nip05.contains(query) { score += 90 }
        }

        if profile.createdAt > .distantPast { score += 10 }
        return score
    }

    private func insertMention(_ profile: ProfileSearchProfile) {
        guard let activeMentionQuery,
            let replacement = ComposerMentionEditing.replacing(
                activeMentionQuery,
                in: newEvent,
                publicKey: profile.publicKey
            )
        else {
            return
        }

        newEvent = replacement.text
        composerSelection = replacement.selection
        self.activeMentionQuery = nil
        mentionSuggestions = []
        isSearchingMentionProfiles = false
        mentionSearchTask?.cancel()
        mentionSearchRequest?.cancel()
        mentionNIP05Task?.cancel()
    }

    private var composerPublicKey: String {
        guard let publicKeyHex = selectedPublicKeyHex else {
            return keyManager.pendingPublicKey
        }

        return bech32_pubkey(publicKeyHex) ?? publicKeyHex
    }

    private var composerAvatarURL: URL? {
        guard let publicKeyHex = selectedPublicKeyHex else { return nil }
        return userProfiles.first { $0.publicKey == publicKeyHex }?.avatarUrl
    }

    private func profile(for publicKey: String) -> RUserProfile? {
        userProfiles.first { $0.publicKey == publicKey }
    }

    private var selectedPublicKeyHex: String? {
        if let privateKeyHex = keyManager.selectedPrivateKeyHex {
            return privkey_to_pubkey(privkey: privateKeyHex)
        }

        guard case .pub(let publicKeyHex) = decode_bech32_key(keyManager.selectedKey) else {
            return nil
        }

        return publicKeyHex
    }

    @MainActor
    private func postEvent() async {
        guard hasPostContent, !isPosting else { return }
        if !trimmedEventContent.isEmpty, !TextNoteFeedPolicy.accepts(content: trimmedEventContent) {
            presentComposerAlert(title: "Couldn't Post", message: TextNoteFeedPolicy.rejectedContentMessage)
            return
        }
        if let error = contentWarning.publicationError {
            presentComposerAlert(title: "Content Not Permitted", message: error)
            return
        }
        let attemptID = MediaUploadDebug.makeAttemptID()
        composerAlert = nil
        MediaUploadDebug.log(
            attemptID,
            "POST tapped textChars=\(trimmedEventContent.count) attachments=\(attachments.count) kinds=\(attachments.map { $0.kind.rawValue }.joined(separator: ","))"
        )

        guard let privateKeyHex = keyManager.selectedPrivateKeyHex else {
            let message = "Save a private key before posting."
            MediaUploadDebug.log(attemptID, "POST aborted reason=missing-private-key")
            presentComposerAlert(title: "Couldn't Post", message: message)
            return
        }

        guard let signer = privkey_to_pubkey(privkey: privateKeyHex), contentSafety.canPublish(as: signer) else {
            presentComposerAlert(title: "Account Restricted", message: AppPublicationError.accountRestricted.localizedDescription)
            return
        }

        let relayUrls = selectedRelayURLs()
        guard !relayUrls.isEmpty else {
            let message = "Select at least one relay before posting."
            MediaUploadDebug.log(attemptID, "POST aborted reason=no-active-relay")
            presentComposerAlert(title: "Couldn't Post", message: message)
            return
        }
        MediaUploadDebug.log(
            attemptID,
            "POST relays=\(relayUrls.map { MediaUploadDebug.endpointLabel($0) }.joined(separator: ","))"
        )

        var pendingContent = composedContent(with: [])

        do {
            isPosting = true
            let uploadedAttachments = try await uploadAttachments(
                privateKeyHex: privateKeyHex,
                attemptID: attemptID
            )
            pendingContent = composedContent(with: uploadedAttachments)
            let mediaMetadata = uploadedAttachments.map(\.metadataTags)
            let draft = NIP01.textNote(
                content: pendingContent,
                isSensitive: includeSensitiveContent,
                sensitiveReason: sensitiveContentReason,
                mediaMetadata: mediaMetadata,
                quoteTarget: quoteContext?.target
            )
            let postEvent = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)
            let fallbackPostEvent: PostEventContent?

            if draft.nips.contains(.nip27) {
                let fallbackDraft = NIP01.textNote(
                    content: pendingContent,
                    isSensitive: includeSensitiveContent,
                    sensitiveReason: sensitiveContentReason,
                    mediaMetadata: mediaMetadata,
                    parseProfileMentions: false,
                    quoteTarget: quoteContext?.target
                )
                fallbackPostEvent = try PostEventContent(
                    privateKeyHex: privateKeyHex,
                    draft: fallbackDraft
                )
            } else {
                fallbackPostEvent = nil
            }

            MediaUploadDebug.log(
                attemptID,
                "DRAFT ready event=\(postEvent.event.id.prefix(8)) contentChars=\(pendingContent.count) imeta=\(mediaMetadata.count)"
            )
            publish(
                postEvent,
                to: relayUrls,
                fallbackPostEvent: fallbackPostEvent,
                attemptID: attemptID
            )
        } catch {
            isPosting = false
            postingStatus = nil
            let reason = userFacingErrorMessage(error)
            let didSavePendingPost = savePendingPost(content: pendingContent)
            MediaUploadDebug.log(
                attemptID,
                "POST failed savedPending=\(didSavePendingPost) errorType=\(String(describing: type(of: error))) reason=\(shortErrorMessage(error))"
            )
            let message = didSavePendingPost
                ? "The post was not sent. A copy was saved to retry.\n\n\(reason)"
                : "Nothing was posted.\n\n\(reason)"
            presentComposerAlert(title: "Couldn't Post", message: message)
        }
    }

    private func selectedRelayURLs() -> [URL] {
        ComposerRelaySelection.urls(from: selectedPostingOptions)
    }

    private func publish(
        _ postEvent: PostEventContent,
        to relayUrls: [URL],
        fallbackPostEvent: PostEventContent? = nil,
        attemptID: String
    ) {
        var completedCount = 0
        var failedCount = 0
        var didPersistAcceptedEvent = false
        var didCompleteComposer = false
        var firstFailureMessage: String?

        print(
            "[Post] SEND event=\(postEvent.event.id.prefix(8)) relays=\(relayUrls.count) contentLength=\(postEvent.content.count)"
        )
        MediaUploadDebug.log(
            attemptID,
            "RELAY send event=\(postEvent.event.id.prefix(8)) count=\(relayUrls.count)"
        )

        for relayUrl in relayUrls {
            postEvent.sendToNostr(relayUrl: relayUrl, contentSafety: contentSafety) { result in
                Task { @MainActor in
                    completedCount += 1

                    switch result {
                    case .success:
                        print(
                            "[Post] ACCEPT event=\(postEvent.event.id.prefix(8)) relay=\(relayUrl.absoluteString)"
                        )
                        if !didPersistAcceptedEvent {
                            didPersistAcceptedEvent = NostrData.shared.persistPublishedTextNote(
                                postEvent.event
                            )
                        }

                        if !didCompleteComposer {
                            didCompleteComposer = true
                            MediaUploadDebug.log(
                                attemptID,
                                "RELAY accepted event=\(postEvent.event.id.prefix(8)) relay=\(MediaUploadDebug.endpointLabel(relayUrl))"
                            )
                            finishPostingSuccess(attemptID: attemptID)
                        }
                    case .failure(let error):
                        failedCount += 1
                        print(
                            "[Post] REJECT event=\(postEvent.event.id.prefix(8)) relay=\(relayUrl.absoluteString) reason=\(shortErrorMessage(error))"
                        )
                        if firstFailureMessage == nil {
                            firstFailureMessage = shortErrorMessage(error)
                        }
                        MediaUploadDebug.log(
                            attemptID,
                            "RELAY rejected event=\(postEvent.event.id.prefix(8)) relay=\(MediaUploadDebug.endpointLabel(relayUrl)) reason=\(shortErrorMessage(error))"
                        )
                    }

                    guard completedCount == relayUrls.count else { return }
                    guard !didCompleteComposer else { return }

                    if failedCount == relayUrls.count, let fallbackPostEvent {
                        print("[Post] RETRY event=\(postEvent.event.id.prefix(8)) mode=plain-text")
                        MediaUploadDebug.log(attemptID, "RELAY retry mode=plain-text-mentions")
                        publish(fallbackPostEvent, to: relayUrls, attemptID: attemptID)
                        return
                    }

                    finishPostingFailure(
                        firstFailureMessage: firstFailureMessage,
                        pendingContent: postEvent.content,
                        attemptID: attemptID
                    )
                }
            }
        }
    }

    @MainActor
    private func finishPostingSuccess(attemptID: String) {
        isPosting = false
        postingStatus = nil
        MediaUploadDebug.log(attemptID, "POST complete")
        EfimerousManager.shared.showMessage("Posted")

        cleanupAttachments()
        newEvent = ""
        contentWarning = .none
        presentationMode.wrappedValue.dismiss()
    }

    @MainActor
    private func finishPostingFailure(
        firstFailureMessage: String?,
        pendingContent: String,
        attemptID: String
    ) {
        isPosting = false
        postingStatus = nil
        let didSavePendingPost = savePendingPost(content: pendingContent)
        let reason = firstFailureMessage ?? "No relay accepted the event."
        MediaUploadDebug.log(
            attemptID,
            "POST relay-failure savedPending=\(didSavePendingPost) reason=\(reason)"
        )
        let message = didSavePendingPost
            ? "No relay accepted the post. A copy was saved to retry.\n\n\(reason)"
            : "No relay accepted the post.\n\n\(reason)"
        presentComposerAlert(title: "Couldn't Post", message: message)
    }

    @discardableResult
    private func savePendingPost(content: String? = nil) -> Bool {
        let content = (content ?? trimmedEventContent)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            return false
        }

        let pendingPost = PendingPost(
            content: content,
            timestamp: Date(),
            isSensitiveContent: includeSensitiveContent,
            sensitiveContentReason: sensitiveContentReason.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        modelContext.insert(pendingPost)
        try? modelContext.save()
        return true
    }

    @MainActor
    private func uploadAttachments(
        privateKeyHex: String,
        attemptID: String
    ) async throws -> [FileCloudUploadResult] {
        guard !attachments.isEmpty else { return [] }
        guard let provider = selectedUploadProvider else {
            MediaUploadDebug.log(attemptID, "UPLOAD aborted reason=no-selected-provider")
            throw FileCloudUploadError.noProvider
        }

        MediaUploadDebug.log(
            attemptID,
            "UPLOAD batch provider=\(provider.title) providerID=\(provider.id) mode=\(provider.uploadMode.rawValue) endpoint=\(MediaUploadDebug.endpointLabel(provider.endpointURL)) count=\(attachments.count) fullQuality=\(fileCloudProviders.usesFullQualityUploads)"
        )

        var results: [FileCloudUploadResult] = []
        results.reserveCapacity(attachments.count)

        for index in attachments.indices {
            if let uploaded = attachments[index].uploadResult {
                MediaUploadDebug.log(
                    attemptID,
                    "UPLOAD reuse index=\(index + 1) host=\(uploaded.url.host ?? "unknown")"
                )
                results.append(uploaded)
                continue
            }

            let attachment = attachments[index]
            guard MediaUploadPolicy.supports(attachment.kind, provider: provider) else {
                MediaUploadDebug.log(
                    attemptID,
                    "UPLOAD unsupported index=\(index + 1) kind=\(attachment.kind.rawValue) provider=\(provider.title)"
                )
                throw ComposerAttachmentError.providerDoesNotSupport(
                    provider.title,
                    attachment.kindLabel
                )
            }

            postingStatus = attachments.count == 1
                ? "Preparing \(attachment.kindLabel.lowercased())"
                : "Preparing \(index + 1) of \(attachments.count)"
            MediaUploadDebug.log(
                attemptID,
                "PREPARE start index=\(index + 1) kind=\(attachment.kind.rawValue) sourceBytes=\(attachment.byteCount) mime=\(attachment.mimeType) captureLocation=\(attachment.includesCaptureLocation)"
            )
            let prepared = try await ComposerAttachmentProcessor.prepare(
                attachment,
                fullQuality: fileCloudProviders.usesFullQualityUploads
            )
            defer {
                if let disposableURL = prepared.disposableURL {
                    ComposerAttachmentFileStore.remove(disposableURL)
                }
            }
            MediaUploadDebug.log(
                attemptID,
                "PREPARE complete index=\(index + 1) outputBytes=\(prepared.uploadFile.byteCount) mime=\(prepared.uploadFile.mimeType) derivedFile=\(prepared.disposableURL != nil) tags=\(prepared.uploadFile.metadataTags.compactMap(\.first).joined(separator: ","))"
            )

            postingStatus = attachments.count == 1
                ? "Uploading \(attachment.kindLabel.lowercased())"
                : "Uploading \(index + 1) of \(attachments.count)"
            let uploaded = try await FileCloudUploader.upload(
                prepared.uploadFile,
                using: provider,
                privateKeyHex: privateKeyHex,
                attemptID: attemptID
            )
            attachments[index].uploadResult = uploaded
            results.append(uploaded)
        }

        postingStatus = "Publishing"
        return results
    }

    private func composedContent(with uploadedAttachments: [FileCloudUploadResult]) -> String {
        var components: [String] = []
        if !trimmedEventContent.isEmpty {
            components.append(trimmedEventContent)
        }
        components.append(contentsOf: uploadedAttachments.map { $0.url.absoluteString })
        if let quoteContext {
            components.append(quoteContext.reference.canonicalLink)
        }
        return components.joined(separator: "\n\n")
    }

    @MainActor
    private func importPhotoPickerItems(_ items: [PhotosPickerItem]) async {
        guard !isPosting else { return }
        isImportingAttachments = true
        defer {
            isImportingAttachments = false
            photoPickerItems = []
        }

        for item in items {
            var importedURL: URL?
            do {
                guard let transferredFile = try await item.loadTransferable(
                    type: ComposerTransferredFile.self
                ) else {
                    throw ComposerAttachmentError.couldNotPrepare("Attachment")
                }
                importedURL = transferredFile.url
                let suggestedType = item.supportedContentTypes.first {
                    $0.conforms(to: .image) || $0.conforms(to: .movie) || $0.conforms(to: .video)
                }
                let attachment = try await Task.detached(priority: .userInitiated) {
                    try ComposerAttachment(
                        sourceURL: transferredFile.url,
                        suggestedContentType: suggestedType
                    )
                }.value
                try addAttachment(attachment)
                MediaUploadDebug.log(
                    "COMPOSER",
                    "IMPORT added kind=\(attachment.kind.rawValue) bytes=\(attachment.byteCount) mime=\(attachment.mimeType) total=\(attachments.count)"
                )
                importedURL = nil
            } catch {
                if let importedURL {
                    ComposerAttachmentFileStore.remove(importedURL)
                }
                let message = userFacingErrorMessage(error)
                MediaUploadDebug.log("COMPOSER", "IMPORT failed reason=\(shortErrorMessage(error))")
                presentComposerAlert(title: "Couldn't Add Attachment", message: message)
            }
        }
    }

    @MainActor
    private func importFile(_ result: Result<[URL], Error>) {
        do {
            guard let sourceURL = try result.get().first else { return }
            isImportingAttachments = true

            Task { @MainActor in
                defer { isImportingAttachments = false }

                do {
                    let attachment = try await Task.detached(priority: .userInitiated) {
                        let localURL = try ComposerAttachmentFileStore.copySecurityScopedFile(sourceURL)
                        do {
                            return try ComposerAttachment(sourceURL: localURL)
                        } catch {
                            ComposerAttachmentFileStore.remove(localURL)
                            throw error
                        }
                    }.value
                    try addAttachment(attachment)
                    MediaUploadDebug.log(
                        "COMPOSER",
                        "IMPORT added kind=\(attachment.kind.rawValue) bytes=\(attachment.byteCount) mime=\(attachment.mimeType) total=\(attachments.count)"
                    )
                } catch {
                    let message = userFacingErrorMessage(error)
                    MediaUploadDebug.log("COMPOSER", "IMPORT failed reason=\(shortErrorMessage(error))")
                    presentComposerAlert(title: "Couldn't Add Attachment", message: message)
                }
            }
        } catch {
            let message = userFacingErrorMessage(error)
            MediaUploadDebug.log("COMPOSER", "IMPORT failed reason=\(shortErrorMessage(error))")
            presentComposerAlert(title: "Couldn't Add Attachment", message: message)
        }
    }

    private func addAttachment(_ attachment: ComposerAttachment) throws {
        guard MediaUploadPolicy.canAdd(
            attachment.kind,
            to: attachments.map(\.kind)
        ) else {
            ComposerAttachmentFileStore.remove(attachment.sourceURL)
            throw ComposerAttachmentError.incompatibleSelection
        }

        attachments.append(attachment)
    }

    private func removeAttachment(id: UUID) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        let attachment = attachments.remove(at: index)
        ComposerAttachmentFileStore.remove(attachment.sourceURL)
        MediaUploadDebug.log(
            "COMPOSER",
            "REMOVE kind=\(attachment.kind.rawValue) bytes=\(attachment.byteCount) remaining=\(attachments.count)"
        )
    }

    private func cancelComposer() {
        cleanupAttachments()
        presentationMode.wrappedValue.dismiss()
    }

    private func cleanupAttachments() {
        attachments.forEach { ComposerAttachmentFileStore.remove($0.sourceURL) }
        attachments.removeAll(keepingCapacity: false)
    }

    private func shortErrorMessage(_ error: Error) -> String {
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            return "Could not post"
        }

        guard message.count > 140 else {
            return message
        }

        return "\(message.prefix(140))..."
    }

    private func userFacingErrorMessage(_ error: Error) -> String {
        if let uploadError = error as? FileCloudUploadError {
            return uploadError.userMessage
        }
        return shortErrorMessage(error)
    }

    @MainActor
    private func presentComposerAlert(title: String, message: String) {
        composerAlert = ComposerAlert(title: title, message: message)
    }
}

private struct ComposerQuotePreview: View {
    let context: QuoteComposerContext

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AvatarView(
                    publicKey: context.event.pubkey,
                    url: context.authorAvatarURL,
                    size: 30
                )

                Text(context.authorDisplayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text(context.event.createdAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            let excerpt = quoteExcerpt
            if !excerpt.isEmpty {
                Text(excerpt)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Quoted post by \(context.authorDisplayName)")
    }

    private var quoteExcerpt: String {
        NostrEventLinks.removingFirstReference(
            from: NostrInlineText.displayContent(context.event.content)
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ComposerAttachmentStrip: View {
    @Binding var attachments: [ComposerAttachment]
    let isInteractionDisabled: Bool
    let onRemove: (UUID) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach($attachments) { $attachment in
                    ComposerAttachmentCard(
                        attachment: $attachment,
                        isInteractionDisabled: isInteractionDisabled,
                        onRemove: { onRemove(attachment.id) }
                    )
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .frame(height: 138)
        .accessibilityLabel("Selected attachments")
    }
}

private struct ComposerAttachmentCard: View {
    @Binding var attachment: ComposerAttachment
    let isInteractionDisabled: Bool
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                attachmentPreview

                Menu {
                    if attachment.kind == .image || attachment.kind == .video {
                        Toggle(isOn: includesCaptureLocation) {
                            Label("Include Capture Location", systemImage: "location")
                        }
                        .disabled(attachment.uploadResult != nil)
                    }

                    Button(role: .destructive, action: onRemove) {
                        Label("Remove Attachment", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.primary, .regularMaterial)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .padding(4)
                .disabled(isInteractionDisabled)
                .accessibilityLabel("Attachment Options")
            }

            Text(attachment.fileName)
                .font(.caption)
                .lineLimit(1)

            HStack(spacing: 4) {
                Text(ByteCountFormatter.string(fromByteCount: attachment.byteCount, countStyle: .file))

                if attachment.uploadResult != nil {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel("Uploaded")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .frame(width: 124, alignment: .leading)
    }

    private var attachmentPreview: some View {
        Group {
            if let thumbnailData = attachment.thumbnailData,
                let image = UIImage(data: thumbnailData)
            {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: attachment.systemImage)
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.08))
            }
        }
        .frame(width: 124, height: 94)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var includesCaptureLocation: Binding<Bool> {
        Binding(
            get: { attachment.includesCaptureLocation },
            set: { newValue in
                attachment.includesCaptureLocation = newValue
                attachment.uploadResult = nil
            }
        )
    }
}

enum ComposerAttachmentCollection {
    static func add(
        _ attachment: ComposerAttachment,
        to attachments: inout [ComposerAttachment]
    ) throws {
        guard MediaUploadPolicy.canAdd(
            attachment.kind,
            to: attachments.map(\.kind)
        ) else {
            ComposerAttachmentFileStore.remove(attachment.sourceURL)
            throw ComposerAttachmentError.incompatibleSelection
        }

        attachments.append(attachment)
    }

    static func remove(id: UUID, from attachments: inout [ComposerAttachment]) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        let attachment = attachments.remove(at: index)
        ComposerAttachmentFileStore.remove(attachment.sourceURL)
    }

    static func cleanup(_ attachments: inout [ComposerAttachment]) {
        attachments.forEach { ComposerAttachmentFileStore.remove($0.sourceURL) }
        attachments.removeAll(keepingCapacity: false)
    }
}

struct ComposerAttachmentPickerButton: View {
    enum LabelStyle {
        case plus
        case paperclip
    }

    @Binding var attachments: [ComposerAttachment]
    @Binding var isImporting: Bool
    let labelStyle: LabelStyle
    let isDisabled: Bool
    let onError: (String) -> Void

    @State private var isPhotoPickerPresented = false
    @State private var isFileImporterPresented = false
    @State private var photoPickerItems: [PhotosPickerItem] = []

    var body: some View {
        Menu {
            Button {
                isPhotoPickerPresented = true
            } label: {
                Label("Photo or Video", systemImage: "photo.on.rectangle")
            }
            .disabled(!canPresentPhotoPicker)

            Button {
                isFileImporterPresented = true
            } label: {
                Label("File", systemImage: "doc")
            }
            .disabled(!attachments.isEmpty)
        } label: {
            Image(systemName: labelStyle == .plus ? "plus" : "paperclip")
                .font(.system(size: 20, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isImporting)
        .accessibilityLabel("Add Attachment")
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $photoPickerItems,
            maxSelectionCount: maximumPhotoPickerSelectionCount,
            matching: .any(of: [.images, .videos]),
            preferredItemEncoding: .current
        )
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.data, .audio],
            allowsMultipleSelection: false,
            onCompletion: importFile
        )
        .onChange(of: photoPickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                await importPhotoPickerItems(items)
            }
        }
    }

    private var maximumPhotoPickerSelectionCount: Int {
        if attachments.isEmpty {
            return MediaUploadPolicy.maximumImageCount
        }
        guard attachments.allSatisfy({ $0.kind == .image }) else { return 1 }
        return max(1, MediaUploadPolicy.maximumImageCount - attachments.count)
    }

    private var canPresentPhotoPicker: Bool {
        attachments.isEmpty
            || (attachments.allSatisfy { $0.kind == .image }
                && attachments.count < MediaUploadPolicy.maximumImageCount)
    }

    @MainActor
    private func importPhotoPickerItems(_ items: [PhotosPickerItem]) async {
        guard !isDisabled else { return }
        isImporting = true
        defer {
            isImporting = false
            photoPickerItems = []
        }

        for item in items {
            var importedURL: URL?
            do {
                guard let transferredFile = try await item.loadTransferable(
                    type: ComposerTransferredFile.self
                ) else {
                    throw ComposerAttachmentError.couldNotPrepare("Attachment")
                }
                importedURL = transferredFile.url
                let suggestedType = item.supportedContentTypes.first {
                    $0.conforms(to: .image) || $0.conforms(to: .movie) || $0.conforms(to: .video)
                }
                let attachment = try await Task.detached(priority: .userInitiated) {
                    try ComposerAttachment(
                        sourceURL: transferredFile.url,
                        suggestedContentType: suggestedType
                    )
                }.value
                try ComposerAttachmentCollection.add(attachment, to: &attachments)
                importedURL = nil
                MediaUploadDebug.log(
                    "COMPOSER",
                    "IMPORT added kind=\(attachment.kind.rawValue) bytes=\(attachment.byteCount) mime=\(attachment.mimeType) total=\(attachments.count)"
                )
            } catch {
                if let importedURL {
                    ComposerAttachmentFileStore.remove(importedURL)
                }
                report(error)
            }
        }
    }

    @MainActor
    private func importFile(_ result: Result<[URL], Error>) {
        do {
            guard let sourceURL = try result.get().first else { return }
            isImporting = true

            Task { @MainActor in
                defer { isImporting = false }

                do {
                    let attachment = try await Task.detached(priority: .userInitiated) {
                        let localURL = try ComposerAttachmentFileStore.copySecurityScopedFile(sourceURL)
                        do {
                            return try ComposerAttachment(sourceURL: localURL)
                        } catch {
                            ComposerAttachmentFileStore.remove(localURL)
                            throw error
                        }
                    }.value
                    try ComposerAttachmentCollection.add(attachment, to: &attachments)
                    MediaUploadDebug.log(
                        "COMPOSER",
                        "IMPORT added kind=\(attachment.kind.rawValue) bytes=\(attachment.byteCount) mime=\(attachment.mimeType) total=\(attachments.count)"
                    )
                } catch {
                    report(error)
                }
            }
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        let message: String
        if let uploadError = error as? FileCloudUploadError {
            message = uploadError.userMessage
        } else {
            let localized = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            message = localized.isEmpty ? "The attachment could not be added." : localized
        }
        MediaUploadDebug.log("COMPOSER", "IMPORT failed reason=\(message)")
        onError(message)
    }
}

private struct ComposerPostButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(
                isEnabled ? Color(uiColor: .systemBackground) : Color(uiColor: .secondaryLabel)
            )
            .frame(minWidth: 58, minHeight: 34)
            .padding(.horizontal, 4)
            .background(
                isEnabled ? Color(uiColor: .label) : Color(uiColor: .secondarySystemFill),
                in: Capsule()
            )
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct ComposerMentionQuery: Equatable {
    let query: String
    let replacementRange: NSRange
}

enum ComposerMentionEditing {
    static func activeQuery(in text: String, selection: NSRange) -> ComposerMentionQuery? {
        let source = text as NSString
        guard selection.length == 0,
            selection.location <= source.length
        else {
            return nil
        }

        var cursor = selection.location
        while cursor > 0 {
            let candidateLocation = cursor - 1
            let scalar = source.character(at: candidateLocation)

            if scalar == 64 { // @
                if candidateLocation > 0 {
                    let previousScalar = source.character(at: candidateLocation - 1)
                    if isIdentifierCharacter(previousScalar) {
                        cursor = candidateLocation
                        continue
                    }
                }

                let queryRange = NSRange(
                    location: candidateLocation + 1,
                    length: selection.location - candidateLocation - 1
                )
                let query = source.substring(with: queryRange)
                guard query.utf16.count <= 256,
                    !query.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) })
                else {
                    return nil
                }

                return ComposerMentionQuery(
                    query: query,
                    replacementRange: NSRange(
                        location: candidateLocation,
                        length: selection.location - candidateLocation
                    )
                )
            }

            if isBoundary(scalar) {
                return nil
            }
            cursor = candidateLocation
        }

        return nil
    }

    static func replacing(
        _ mention: ComposerMentionQuery,
        in text: String,
        publicKey: String
    ) -> (text: String, selection: NSRange)? {
        guard ProfileSearchProfile.isValidPublicKey(publicKey),
            let npub = bech32_pubkey(publicKey)
        else {
            return nil
        }

        let source = text as NSString
        guard mention.replacementRange.location >= 0,
            NSMaxRange(mention.replacementRange) <= source.length,
            source.substring(with: mention.replacementRange).hasPrefix("@")
        else {
            return nil
        }

        let nextLocation = NSMaxRange(mention.replacementRange)
        let alreadyHasTrailingWhitespace = nextLocation < source.length
            && isBoundary(source.character(at: nextLocation))
        let replacement = "@\(npub)" + (alreadyHasTrailingWhitespace ? "" : " ")
        let updated = source.replacingCharacters(in: mention.replacementRange, with: replacement)
        let selection = NSRange(
            location: mention.replacementRange.location + (replacement as NSString).length,
            length: 0
        )
        return (updated, selection)
    }

    private static func isIdentifierCharacter(_ scalar: unichar) -> Bool {
        guard let unicodeScalar = UnicodeScalar(scalar) else { return false }
        return CharacterSet.alphanumerics.contains(unicodeScalar)
            || unicodeScalar == "_"
    }

    private static func isBoundary(_ scalar: unichar) -> Bool {
        guard let unicodeScalar = UnicodeScalar(scalar) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(unicodeScalar)
    }
}

private struct NostrComposerInput: View {
    @Binding var text: String
    @Binding var selection: NSRange
    @Binding var activeMentionQuery: ComposerMentionQuery?
    let placeholder: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }

            NostrComposerTextView(
                text: $text,
                selection: $selection,
                activeMentionQuery: $activeMentionQuery
            )
        }
    }
}

private struct NostrComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    @Binding var activeMentionQuery: ComposerMentionQuery?

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.isOpaque = false
        textView.isScrollEnabled = false
        textView.keyboardDismissMode = .interactive
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.setContentHuggingPriority(.required, for: .vertical)
        textView.font = .preferredFont(forTextStyle: .body)
        textView.textColor = .label
        context.coordinator.applyHighlighting(to: textView, text: text)
        return textView
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: UITextView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let fittingSize = uiView.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        return CGSize(width: width, height: max(44, fittingSize.height))
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.parent = self
        textView.adjustsFontForContentSizeCategory = true

        let textChangedExternally = textView.text != text
        if textChangedExternally {
            context.coordinator.applyHighlighting(
                to: textView,
                text: text,
                selectedRange: selection
            )
        } else if textView.selectedRange != selection {
            context.coordinator.applySelection(selection, to: textView)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: NostrComposerTextView
        private var isApplyingAttributes = false

        init(parent: NostrComposerTextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isApplyingAttributes else { return }

            parent.text = textView.text
            parent.selection = textView.selectedRange
            parent.activeMentionQuery = ComposerMentionEditing.activeQuery(
                in: textView.text,
                selection: textView.selectedRange
            )
            guard textView.markedTextRange == nil else { return }
            applyHighlighting(to: textView, text: textView.text)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isApplyingAttributes else { return }
            parent.selection = textView.selectedRange
            parent.activeMentionQuery = ComposerMentionEditing.activeQuery(
                in: textView.text,
                selection: textView.selectedRange
            )
        }

        func applyHighlighting(
            to textView: UITextView,
            text: String,
            selectedRange: NSRange? = nil
        ) {
            let selectedRange = selectedRange ?? textView.selectedRange
            let contentOffset = textView.contentOffset
            let font = textView.font ?? .preferredFont(forTextStyle: .body)

            isApplyingAttributes = true
            textView.attributedText = Self.attributedString(
                for: text,
                font: font,
                textColor: textView.textColor ?? .label
            )
            textView.typingAttributes = [
                .font: font,
                .foregroundColor: textView.textColor ?? .label,
            ]
            textView.selectedRange = Self.clampedRange(selectedRange, length: textView.attributedText.length)
            textView.setContentOffset(contentOffset, animated: false)
            isApplyingAttributes = false
        }

        func applySelection(_ selection: NSRange, to textView: UITextView) {
            let clampedSelection = Self.clampedRange(
                selection,
                length: textView.attributedText.length
            )
            guard textView.selectedRange != clampedSelection else { return }

            isApplyingAttributes = true
            textView.selectedRange = clampedSelection
            isApplyingAttributes = false
        }

        private static func attributedString(
            for text: String,
            font: UIFont,
            textColor: UIColor
        ) -> NSAttributedString {
            let attributed = NSMutableAttributedString(
                string: text,
                attributes: [
                    .font: font,
                    .foregroundColor: textColor,
                ]
            )

            let descriptor = font.fontDescriptor.withSymbolicTraits(.traitBold) ?? font.fontDescriptor
            let boldFont = UIFont(descriptor: descriptor, size: font.pointSize)

            for range in NostrInlineText.emphasisRanges(in: text) {
                attributed.addAttribute(
                    .font,
                    value: boldFont,
                    range: NSRange(range, in: text)
                )
            }

            return attributed
        }

        private static func clampedRange(_ range: NSRange, length: Int) -> NSRange {
            let location = min(range.location, length)
            let remainingLength = max(0, length - location)
            return NSRange(location: location, length: min(range.length, remainingLength))
        }
    }
}

private struct ComposerMentionSuggestionList: View {
    let profiles: [ProfileSearchProfile]
    let isSearching: Bool
    let onSelect: (ProfileSearchProfile) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(profiles) { profile in
                Button {
                    onSelect(profile)
                } label: {
                    HStack(spacing: 10) {
                        AvatarView(publicKey: profile.publicKey, url: profile.avatarURL, size: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayName(for: profile))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Text(secondaryLabel(for: profile))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Image(systemName: "at")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if profile.id != profiles.last?.id {
                    Divider().padding(.leading, 54)
                }
            }

            if isSearching {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Searching profiles…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mention suggestions")
    }

    private func displayName(for profile: ProfileSearchProfile) -> String {
        profile.name.isValidName()
            ? profile.name
            : (bech32_pubkey(profile.publicKey) ?? profile.publicKey).accordionString(index: 8)
    }

    private func secondaryLabel(for profile: ProfileSearchProfile) -> String {
        let nip05 = profile.nip05.trimmingCharacters(in: .whitespacesAndNewlines)
        if !nip05.isEmpty { return nip05 }
        return (bech32_pubkey(profile.publicKey) ?? profile.publicKey).accordionString(index: 10)
    }
}

private struct ComposerMentionPreviewList: View {
    let publicKeys: [String]
    let profile: (String) -> RUserProfile?

    var body: some View {
        if !publicKeys.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(publicKeys, id: \.self) { publicKey in
                    ComposerMentionPreviewRow(
                        publicKey: publicKey,
                        profile: profile(publicKey)
                    )
                }
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}

private struct ComposerMentionPreviewRow: View {
    let publicKey: String
    let profile: RUserProfile?

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(publicKey: publicKey, url: profile?.avatarUrl, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(shortPublicKey)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text("Mention")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(displayName), mention")
    }

    private var displayName: String {
        MessagingProfileText.displayName(for: profile, publicKey: publicKey)
    }

    private var shortPublicKey: String {
        (bech32_pubkey(publicKey) ?? publicKey).accordionString(index: 10)
    }
}

// Model for pending posts
@Model
final class PendingPost {
    var content: String
    var timestamp: Date
    var isSensitiveContent: Bool = false
    var sensitiveContentReason: String = ""

    init(
        content: String,
        timestamp: Date,
        isSensitiveContent: Bool = false,
        sensitiveContentReason: String = ""
    ) {
        self.content = content
        self.timestamp = timestamp
        self.isSensitiveContent = isSensitiveContent
        self.sensitiveContentReason = sensitiveContentReason
    }
}


struct NewEventView_Previews: PreviewProvider {
  static var previews: some View {
    NewEventView()
      .environmentObject(Coordinator())
      .environmentObject(KeyManager())
      .environmentObject(NostrData.shared.initPreview())
      .modelContainer(NostrData.shared.modelContainer)
  }
}

//BLURRED SHEET

extension View {
  // MARK: Custom View Modifier
  func blurredSheet<Content: View>(
    _ style: AnyShapeStyle, show: Binding<Bool>,
    onDismiss:
      @escaping () -> Void, @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    self
      .sheet(isPresented: show, onDismiss: onDismiss) {
        content()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .presentationBackground(style)
      }
  }
}
