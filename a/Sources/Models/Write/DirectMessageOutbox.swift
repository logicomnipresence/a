// a

import Foundation
import SwiftData
import UniformTypeIdentifiers

struct DirectMessageSender: Equatable {
  let privateKeyHex: String
  let publicKey: String
  let relayURLs: [URL]

  init?(privateKeyHex: String?, relayURLs: [URL]) {
    guard let privateKeyHex,
      let publicKey = privkey_to_pubkey(privkey: privateKeyHex)
    else {
      return nil
    }

    self.privateKeyHex = privateKeyHex
    self.publicKey = publicKey
    self.relayURLs = relayURLs
  }
}

enum DirectMessageDeliveryStatus {
  static let sending = "sending"
  static let sent = "sent"
  static let failed = "failed"
}

/// App-scoped queue for outgoing direct messages.
///
/// Every message is persisted optimistically as soon as the user sends it and
/// then delivered by its own task, so the composer never blocks and leaving the
/// conversation does not cancel in-flight deliveries. Failures are recorded on
/// the message row so the conversation can offer retry and delete actions.
@MainActor
final class DirectMessageOutbox: ObservableObject {
  /// Incremented after every persisted change so conversation views can refresh.
  @Published private(set) var revision = 0
  @Published private(set) var deliveringMessageIDs = Set<String>()

  private struct PendingAttachmentSend {
    let messageID: String
    let attachment: ComposerAttachment
    let createdAt: Date
  }

  private let modelContainer: ModelContainer
  private let modelContext: ModelContext
  private let messagingService: MessagingService
  private let fileCloudProviders: FileCloudProviderStore
  private let contentSafety: ContentSafetyStore
  private var deliveryTasks: [String: Task<Void, Never>] = [:]
  init(
    modelContainer: ModelContainer,
    contentSafety: ContentSafetyStore,
    messagingService: MessagingService = MessagingService(),
    fileCloudProviders: FileCloudProviderStore = .shared
  ) {
    self.modelContainer = modelContainer
    self.contentSafety = contentSafety
    self.modelContext = ModelContext(modelContainer)
    self.messagingService = messagingService
    self.fileCloudProviders = fileCloudProviders
  }

  func isDelivering(messageID: String) -> Bool {
    deliveringMessageIDs.contains(messageID)
  }

  // MARK: - Sending

  func sendText(
    _ content: String,
    to peerPublicKey: String,
    from sender: DirectMessageSender
  ) throws {
    try contentSafety.requirePublication(as: sender.publicKey)
    let message = try messagingService.buildDirectMessage(
      currentUserPublicKey: sender.publicKey,
      peerPublicKey: peerPublicKey,
      content: content
    )
    try persistOptimisticMessage(message, peerPublicKey: peerPublicKey, sender: sender)

    startDelivery(for: message.id) { [self] in
      _ = await deliver(message, sender: sender)
    }
  }

  func sendAttachments(
    _ attachments: [ComposerAttachment],
    to peerPublicKey: String,
    from sender: DirectMessageSender
  ) throws {
    guard !attachments.isEmpty else { return }
    try contentSafety.requirePublication(as: sender.publicKey)

    let sends = try persistOptimisticAttachments(
      attachments,
      peerPublicKey: peerPublicKey,
      sender: sender
    )

    for send in sends {
      startDelivery(for: send.messageID) { [self] in
        _ = await deliverAttachment(send, peerPublicKey: peerPublicKey, sender: sender)
      }
    }
  }

  func retry(messageID: String, from sender: DirectMessageSender) {
    guard contentSafety.canPublish(as: sender.publicKey) else { return }
    guard !isDelivering(messageID: messageID),
      let row = existingMessage(id: messageID) ?? existingMessage(rumorId: messageID),
      row.deliveryState == DirectMessageDeliveryStatus.failed,
      row.senderPublicKey == sender.publicKey,
      let peerPublicKey = row.peerPublicKey(for: sender.publicKey)
    else {
      return
    }

    if let localAttachment = row.localAttachment {
      retryLocalAttachment(
        row,
        localAttachment: localAttachment,
        peerPublicKey: peerPublicKey,
        sender: sender
      )
      return
    }

    let message = MessagingPlaintextMessage(
      id: row.rumorId,
      conversation: .direct(
        currentUserPublicKey: sender.publicKey,
        peerPublicKey: peerPublicKey
      ),
      senderPublicKey: sender.publicKey,
      content: row.content,
      createdAt: row.createdAt,
      eventKind: row.eventKind,
      attachment: row.attachment
    )

    updateMessage(
      rumorId: message.id,
      deliveryState: DirectMessageDeliveryStatus.sending,
      errorMessage: nil,
      wrapEventIds: [],
      relayURLs: []
    )
    startDelivery(for: row.id) { [self] in
      _ = await deliver(message, sender: sender)
    }
  }

  func deleteFailedMessage(id: String) throws {
    guard let row = existingMessage(id: id) ?? existingMessage(rumorId: id),
      row.deliveryState == DirectMessageDeliveryStatus.failed,
      !isDelivering(messageID: row.id)
    else {
      return
    }

    if let localURL = row.localAttachment?.fileURL {
      ComposerAttachmentFileStore.remove(localURL)
    }
    modelContext.delete(row)
    try saveContext()
  }

  /// Marks messages that were still "sending" when the process last exited as
  /// failed so they can be retried instead of spinning forever.
  func recoverInterruptedSends() {
    let sendingState = DirectMessageDeliveryStatus.sending
    let descriptor = FetchDescriptor<RDirectMessage>(
      predicate: #Predicate { $0.deliveryState == sendingState }
    )
    guard let rows = try? modelContext.fetch(descriptor) else { return }

    let interrupted = rows.filter { deliveryTasks[$0.id] == nil }
    guard !interrupted.isEmpty else { return }

    for row in interrupted {
      row.deliveryState = DirectMessageDeliveryStatus.failed
      row.errorMessage = "Sending was interrupted."
    }
    try? saveContext()
  }

  static func userFacingMessage(for error: Error) -> String {
    if let uploadError = error as? FileCloudUploadError {
      return uploadError.userMessage
    }
    if let messagingFailure = error as? MessagingSendFailure {
      return messagingFailure.userMessage
    }
    if let messagingError = error as? MessagingError {
      return messagingError.userMessage
    }
    if let localizedError = error as? LocalizedError,
      let description = localizedError.errorDescription
    {
      return description
    }
    return "The message could not be sent."
  }

  // MARK: - Delivery

  private func startDelivery(
    for messageID: String,
    operation: @escaping @MainActor () async -> Void
  ) {
    deliveryTasks[messageID]?.cancel()
    deliveringMessageIDs.insert(messageID)
    deliveryTasks[messageID] = Task { [weak self] in
      await operation()
      guard let self else { return }
      deliveryTasks[messageID] = nil
      deliveringMessageIDs.remove(messageID)
    }
  }

  private func deliver(
    _ message: MessagingPlaintextMessage,
    sender: DirectMessageSender
  ) async -> Bool {
    guard contentSafety.canPublish(as: sender.publicKey) else {
      updateMessage(
        rumorId: message.id, deliveryState: DirectMessageDeliveryStatus.failed,
        errorMessage: AppPublicationError.accountRestricted.localizedDescription,
        wrapEventIds: [], relayURLs: []
      )
      return false
    }
    let result = await withCheckedContinuation { continuation in
      messagingService.send(
        MessagingSendRequest(
          message: message,
          senderPrivateKeyHex: sender.privateKeyHex,
          relayURLs: sender.relayURLs
        ),
        authorizePublication: { [contentSafety] in
          try contentSafety.requirePublication(as: sender.publicKey)
        }
      ) { result in
        continuation.resume(returning: result)
      }
    }

    switch result {
    case .success(let sendResult):
      updateMessage(
        rumorId: message.id,
        deliveryState: DirectMessageDeliveryStatus.sent,
        errorMessage: nil,
        wrapEventIds: sendResult.wrapEventIds,
        relayURLs: sendResult.relayURLs.map(\.absoluteString)
      )
      return true
    case .failure(let error):
      let sendFailure = error as? MessagingSendFailure
      updateMessage(
        rumorId: message.id,
        deliveryState: DirectMessageDeliveryStatus.failed,
        errorMessage: Self.userFacingMessage(for: error),
        wrapEventIds: sendFailure?.wrapEventIds ?? [],
        relayURLs: []
      )
      return false
    }
  }

  private func deliverAttachment(
    _ send: PendingAttachmentSend,
    peerPublicKey: String,
    sender: DirectMessageSender
  ) async -> Bool {
    defer {
      if existingMessage(id: send.messageID)?.localAttachment == nil {
        ComposerAttachmentFileStore.remove(send.attachment.sourceURL)
      }
    }

    do {
      try contentSafety.requirePublication(as: sender.publicKey)
      let message = try await prepareFileMessage(
        send.attachment,
        createdAt: send.createdAt,
        peerPublicKey: peerPublicKey,
        sender: sender
      )
      guard completeOptimisticAttachment(id: send.messageID, with: message) else {
        throw MessagingError.localPersistenceFailed
      }
      return await deliver(message, sender: sender)
    } catch is CancellationError {
      updateMessage(
        id: send.messageID,
        deliveryState: DirectMessageDeliveryStatus.failed,
        errorMessage: "Send canceled."
      )
    } catch {
      updateMessage(
        id: send.messageID,
        deliveryState: DirectMessageDeliveryStatus.failed,
        errorMessage: Self.userFacingMessage(for: error)
      )
    }
    return false
  }

  private func retryLocalAttachment(
    _ row: RDirectMessage,
    localAttachment: MessagingLocalAttachment,
    peerPublicKey: String,
    sender: DirectMessageSender
  ) {
    guard FileManager.default.fileExists(atPath: localAttachment.fileURL.path) else {
      updateMessage(
        id: row.id,
        deliveryState: DirectMessageDeliveryStatus.failed,
        errorMessage: "The selected file is no longer available."
      )
      return
    }

    let attachment: ComposerAttachment
    do {
      attachment = try ComposerAttachment(
        sourceURL: localAttachment.fileURL,
        suggestedContentType: UTType(mimeType: localAttachment.mimeType)
      )
    } catch {
      updateMessage(
        id: row.id,
        deliveryState: DirectMessageDeliveryStatus.failed,
        errorMessage: Self.userFacingMessage(for: error)
      )
      return
    }

    updateMessage(
      id: row.id,
      deliveryState: DirectMessageDeliveryStatus.sending,
      errorMessage: nil
    )
    let send = PendingAttachmentSend(
      messageID: row.id,
      attachment: attachment,
      createdAt: row.createdAt
    )
    startDelivery(for: row.id) { [self] in
      _ = await deliverAttachment(send, peerPublicKey: peerPublicKey, sender: sender)
    }
  }

  private func prepareFileMessage(
    _ attachment: ComposerAttachment,
    createdAt: Date,
    peerPublicKey: String,
    sender: DirectMessageSender
  ) async throws -> MessagingPlaintextMessage {
    let providers = fileCloudProviders.encryptedBlobProviders
    guard !providers.isEmpty else {
      throw FileCloudUploadError.noEncryptedBlobProvider
    }

    let prepared = try await ComposerAttachmentProcessor.prepare(
      attachment,
      fullQuality: fileCloudProviders.usesFullQualityUploads
    )
    defer {
      if let disposableURL = prepared.disposableURL {
        ComposerAttachmentFileStore.remove(disposableURL)
      }
    }

    let encrypted = try await NIP17FileCrypto.encrypt(prepared.uploadFile)
    defer { try? FileManager.default.removeItem(at: encrypted.disposableURL) }

    let uploaded = try await uploadEncryptedAttachment(
      encrypted.uploadFile,
      using: providers,
      privateKeyHex: sender.privateKeyHex
    )
    let descriptor = encrypted.attachment(uploadURL: uploaded.url)
    _ = try? await NIP17FileCrypto.cacheDecryptedSource(
      prepared.uploadFile.fileURL,
      for: descriptor
    )
    return try messagingService.buildFileMessage(
      currentUserPublicKey: sender.publicKey,
      peerPublicKey: peerPublicKey,
      attachment: descriptor,
      createdAt: createdAt
    )
  }

  private func uploadEncryptedAttachment(
    _ file: FileCloudUploadFile,
    using providers: [FileCloudProvider],
    privateKeyHex: String
  ) async throws -> FileCloudUploadResult {
    var lastError: Error?

    for provider in providers {
      do {
        guard let publicKey = privkey_to_pubkey(privkey: privateKeyHex) else { throw MessagingError.invalidConversation }
        try contentSafety.requirePublication(as: publicKey)
        return try await FileCloudUploader.upload(
          file,
          using: provider,
          privateKeyHex: privateKeyHex
        )
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        lastError = error
        #if DEBUG
          print(
            "[MediaUpload][DM] provider=\(provider.title) failed reason=\(error.localizedDescription)"
          )
        #endif
      }
    }

    throw lastError ?? FileCloudUploadError.noEncryptedBlobProvider
  }

  // MARK: - Persistence

  private func persistOptimisticMessage(
    _ message: MessagingPlaintextMessage,
    peerPublicKey: String,
    sender: DirectMessageSender
  ) throws {
    if existingMessage(rumorId: message.id) != nil {
      return
    }

    modelContext.insert(
      RDirectMessage(
        id: message.id,
        rumorId: message.id,
        conversationID: RDirectMessage.conversationID(sender.publicKey, peerPublicKey),
        peerPubkey: peerPublicKey,
        senderPublicKey: sender.publicKey,
        recipientPublicKey: peerPublicKey,
        content: message.content,
        createdAt: message.createdAt,
        isFromCurrentUser: true,
        deliveryState: DirectMessageDeliveryStatus.sending,
        errorMessage: nil,
        wrapEventIds: [],
        protocolKind: MessagingProtocolKind.nip17.rawValue,
        eventKind: message.eventKind,
        attachment: message.attachment
      )
    )

    do {
      try saveContext()
    } catch {
      throw MessagingError.localPersistenceFailed
    }
  }

  private func persistOptimisticAttachments(
    _ attachments: [ComposerAttachment],
    peerPublicKey: String,
    sender: DirectMessageSender
  ) throws -> [PendingAttachmentSend] {
    let baseDate = Date()
    let sends = attachments.enumerated().map { index, attachment in
      let messageID = "local-\(UUID().uuidString.lowercased())"
      let createdAt = baseDate.addingTimeInterval(Double(index) / 1_000)
      let localAttachment = MessagingLocalAttachment(
        fileURL: attachment.sourceURL,
        mimeType: attachment.mimeType,
        fileName: attachment.fileName
      )
      modelContext.insert(
        RDirectMessage(
          id: messageID,
          rumorId: messageID,
          conversationID: RDirectMessage.conversationID(sender.publicKey, peerPublicKey),
          peerPubkey: peerPublicKey,
          senderPublicKey: sender.publicKey,
          recipientPublicKey: peerPublicKey,
          content: localAttachment.displayLabel,
          createdAt: createdAt,
          isFromCurrentUser: true,
          deliveryState: DirectMessageDeliveryStatus.sending,
          errorMessage: nil,
          wrapEventIds: [],
          protocolKind: MessagingProtocolKind.nip17.rawValue,
          eventKind: MessagingFileAttachment.eventKind,
          localAttachment: localAttachment
        )
      )
      return PendingAttachmentSend(
        messageID: messageID,
        attachment: attachment,
        createdAt: createdAt
      )
    }

    do {
      try saveContext()
    } catch {
      throw MessagingError.localPersistenceFailed
    }
    return sends
  }

  private func completeOptimisticAttachment(
    id: String,
    with message: MessagingPlaintextMessage
  ) -> Bool {
    guard let row = existingMessage(id: id) else { return false }

    row.rumorId = message.id
    row.content = message.content
    row.deliveryState = DirectMessageDeliveryStatus.sending
    row.errorMessage = nil
    row.protocolKind = MessagingProtocolKind.nip17.rawValue
    row.eventKind = message.eventKind
    row.attachment = message.attachment
    row.localAttachment = nil

    do {
      try saveContext()
      return true
    } catch {
      return false
    }
  }

  private func updateMessage(
    rumorId: String,
    deliveryState: String,
    errorMessage: String?,
    wrapEventIds: [String],
    relayURLs: [String]
  ) {
    guard let row = existingMessage(rumorId: rumorId) else { return }

    row.deliveryState = deliveryState
    row.errorMessage = errorMessage
    row.wrapEventIds = Self.mergedUnique(row.wrapEventIds, wrapEventIds, caseInsensitive: false)
    row.relayURLs = Self.mergedUnique(row.relayURLs, relayURLs, caseInsensitive: true)
    try? saveContext()
  }

  private func updateMessage(
    id: String,
    deliveryState: String,
    errorMessage: String?
  ) {
    guard let row = existingMessage(id: id) else { return }

    row.deliveryState = deliveryState
    row.errorMessage = errorMessage
    try? saveContext()
  }

  private func saveContext() throws {
    do {
      try modelContext.save()
    } catch {
      modelContext.rollback()
      throw error
    }
    revision += 1
  }

  private func existingMessage(id: String) -> RDirectMessage? {
    var descriptor = FetchDescriptor<RDirectMessage>(
      predicate: #Predicate { $0.id == id }
    )
    descriptor.fetchLimit = 1
    return try? modelContext.fetch(descriptor).first
  }

  private func existingMessage(rumorId: String) -> RDirectMessage? {
    var descriptor = FetchDescriptor<RDirectMessage>(
      predicate: #Predicate { $0.rumorId == rumorId || $0.id == rumorId }
    )
    descriptor.fetchLimit = 1
    return try? modelContext.fetch(descriptor).first
  }

  private static func mergedUnique(
    _ current: [String],
    _ incoming: [String],
    caseInsensitive: Bool
  ) -> [String] {
    var result = current
    var seen = Set(current.map { caseInsensitive ? $0.lowercased() : $0 })

    for value in incoming {
      let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
      let key = caseInsensitive ? normalized.lowercased() : normalized
      guard !normalized.isEmpty, seen.insert(key).inserted else { continue }
      result.append(normalized)
    }

    return result
  }
}
