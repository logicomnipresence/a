import NostrKit
import SwiftUI
import UIKit

struct ThreadView: View {
  @EnvironmentObject private var nostrData: NostrData
  @EnvironmentObject private var navigation: AppNavigation
  @EnvironmentObject private var keyManager: KeyManager
  @EnvironmentObject private var coordinator: Coordinator
  @EnvironmentObject private var contentSafety: ContentSafetyStore
  @EnvironmentObject private var mediaPresenter: EventMediaPresenter
  @Environment(\.modelContext) private var modelContext

  @StateObject private var controller: ThreadController
  @StateObject private var eventPresenter = FeedEventPresenter()
  @State private var repository: NostrThreadRepository?
  @State private var draftText = ""
  @State private var isPosting = false
  @State private var publishError: String?
  @State private var failedEvent: PostEventContent?
  @State private var attachments: [ComposerAttachment] = []
  @State private var isImportingAttachments = false
  @State private var postingStatus: String?
  @State private var postTask: Task<Void, Never>?
  @ObservedObject private var fileCloudProviders = FileCloudProviderStore.shared

  init(target: ThreadTarget) {
    _controller = StateObject(wrappedValue: ThreadController(target: target))
  }

  var body: some View {
    let state = focusState
    let focusedRow = Self.focusedRow(for: state)
    // The opened note is its own row, pinned to the top while the
    // conversation above it loads into the header; scrolling up reveals it.
    // Cells carry their own spacing so the header's thread line runs
    // straight into the opened note.
    FeedCollectionView(
      header: Self.header(for: state),
      rows: (focusedRow.map { [$0] } ?? []) + replyRows,
      footer: repliesFooter,
      pinnedRowID: focusedRow?.id,
      rowSpacing: 0,
      contentInsets: NSDirectionalEdgeInsets(top: 12, leading: 0, bottom: 24, trailing: 0),
      headerContent: { state in
        Group {
          if case .item(let item, let above) = state {
            conversationAbove(item, above)
              .padding(.horizontal, 16)
          } else {
            VStack(alignment: .leading, spacing: 16) {
              focusedSection(state)
              Divider()
            }
            .padding(.bottom, 16)
          }
        }
        .feedCellEnvironment(cellEnvironment)
      },
      rowContent: { row in
        Group {
          switch row {
          case .focused(let item, let replyingTo):
            VStack(alignment: .leading, spacing: 16) {
              EventView(threadItem: item, layout: .threadFocus, replyingToPublicKey: replyingTo)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
              Divider()
            }
            .padding(.bottom, 16)
          case .reply(let node, let endsGroup):
            // Rows of one top-level branch touch, so the connectors drawn
            // in each run unbroken from row to row.
            VStack(alignment: .leading, spacing: 0) {
              EventView(threadItem: node.item, layout: .threadReply)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, ThreadTreeConnectors.indent(node.depth))
                .padding(.horizontal, 16)
              if endsGroup {
                Divider()
                  .padding(.bottom, 16)
              }
            }
            .background(alignment: .topLeading) {
              ThreadTreeConnectors(node: node)
            }
          }
        }
        .feedCellEnvironment(cellEnvironment)
      },
      footerContent: { footer in
        repliesFooterView(footer)
          .feedCellEnvironment(cellEnvironment)
      },
      onNearEnd: {
        controller.loadOlderReplies()
      }
    )
    // Rows scroll beneath the navigation bar; the list insets its content by
    // the bar's safe area itself.
    .ignoresSafeArea(.container, edges: .top)
    .navigationTitle(navigationTitle)
    .navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if canShowComposer {
        replyComposer
      }
    }
    .feedEventPresentations(eventPresenter)
    .onAppear {
      let repository = repository ?? NostrThreadRepository(nostrData: nostrData)
      self.repository = repository
      controller.start(repository: repository)
    }
    .onDisappear {
      controller.cancel()
      let hadActivePost = postTask != nil
      postTask?.cancel()
      postTask = nil
      if !hadActivePost {
        ComposerAttachmentCollection.cleanup(&attachments)
      }
    }
  }

  private var cellEnvironment: FeedCellEnvironment {
    FeedCellEnvironment(
      nostrData: nostrData,
      navigation: navigation,
      keyManager: keyManager,
      coordinator: coordinator,
      contentSafety: contentSafety,
      mediaPresenter: mediaPresenter,
      eventPresenter: eventPresenter,
      modelContext: modelContext
    )
  }

  private var focusState: ThreadFocusState {
    if let focusedItem = controller.focusedItem {
      if contentSafety.isBlocked(focusedItem.publicKey) {
        return .blocked(publicKey: focusedItem.publicKey)
      }
      if contentSafety.isEventHidden(focusedItem.id) {
        return .hidden(eventID: focusedItem.id)
      }
      return .item(
        focusedItem,
        above: ThreadConversationAbove(
          ancestors: controller.ancestors.filter {
            !contentSafety.isBlocked($0.publicKey) && !contentSafety.isEventHidden($0.id)
          },
          isLoading: controller.isLoadingAncestors,
          earlierReference: controller.earlierAncestorReference
        )
      )
    }
    if controller.isLoadingFocusedItem {
      return .loading
    }
    if controller.target.focused.eventID == nil {
      return .external(query: controller.target.focused.parentQueryValue)
    }
    return .unavailable(canRetry: controller.errorMessage != nil)
  }

  private var repliesFooter: ThreadRepliesFooter {
    if visibleReplies.isEmpty {
      if controller.isLoadingInitialReplies || controller.isLoadingThreadEvents {
        return .loadingInitial
      }
      if activeRelayURLs.isEmpty {
        return .noRelays
      }
      return controller.hasReachedReplyEnd ? .noReplies : .noRepliesFound
    }
    if controller.isLoadingOlderReplies {
      return .loadingOlder
    }
    if let errorMessage = controller.errorMessage {
      return .failed(errorMessage)
    }
    return controller.canLoadOlderReplies ? .more : .end
  }

  /// The header shows the conversation above the opened note (nothing when
  /// there is none), or the state standing in for the note.
  private static func header(for state: ThreadFocusState) -> ThreadFocusState? {
    guard case .item(_, let above) = state else { return state }
    return above.isEmpty ? nil : state
  }

  private static func focusedRow(for state: ThreadFocusState) -> ThreadRow? {
    guard case .item(let item, let above) = state else { return nil }
    return .focused(item, replyingTo: replyingToPublicKey(for: item, above: above.ancestors))
  }

  @ViewBuilder
  private func focusedSection(_ state: ThreadFocusState) -> some View {
    switch state {
    case .blocked(let publicKey):
      ContentUnavailableView {
        Label("Account Blocked", systemImage: "person.crop.circle.badge.xmark")
      } description: {
        Text("This account and its post are hidden for the active key.")
      } actions: {
        Button("Unblock") {
          unblock(publicKey)
        }
        .buttonStyle(.bordered)
      }
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 16)
    case .hidden(let eventID):
      ContentUnavailableView {
        Label("Post Hidden", systemImage: "eye.slash")
      } description: {
        Text("You hid this post on this device.")
      } actions: {
        Button("Restore Post") {
          contentSafety.unhideEvent(eventID)
        }
        .buttonStyle(.bordered)
      }
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 16)
    case .item:
      // Shown as the conversation header plus the focused row.
      EmptyView()
    case .loading:
      ThreadEventSkeleton(count: 1)
    case .external(let query):
      externalTargetHeader(query: query)
        .padding(.horizontal, 16)
    case .unavailable(let canRetry):
      Group {
        ContentUnavailableView(
          "Post Unavailable",
          systemImage: "exclamationmark.bubble",
          description: Text("This event was not returned by your active relays.")
        )
        .frame(maxWidth: .infinity)

        if canRetry {
          Button("Try Again") {
            controller.retry()
          }
          .buttonStyle(.bordered)
          .frame(maxWidth: .infinity)
        }
      }
      .padding(.horizontal, 16)
    }
  }

  /// The conversation leading to the focused note, oldest first, each row
  /// joined to the next by a line under its avatar.
  @ViewBuilder
  private func conversationAbove(_ item: ThreadItem, _ above: ThreadConversationAbove) -> some View {
    let ancestors = above.ancestors

    if let earlier = above.earlierReference {
      Button {
        navigation.push(.thread(target: ThreadTarget(focused: earlier, root: item.root)))
      } label: {
        Label("Show Earlier Notes", systemImage: "arrow.up")
          .font(.footnote.weight(.semibold))
      }
      .buttonStyle(.borderless)
      .padding(.bottom, 12)
      .accessibilityHint("Opens the conversation above these notes")
    }

    ForEach(Array(ancestors.enumerated()), id: \.element.id) { index, ancestor in
      EventView(
        threadItem: ancestor,
        layout: .threadAncestor,
        replyingToPublicKey: Self.replyingToPublicKey(
          for: ancestor,
          above: Array(ancestors.prefix(index))
        )
      )
    }

    if above.isLoading {
      ThreadEventSkeleton(count: 1)
        .padding(.horizontal, -16)
        .padding(.bottom, 12)
        .accessibilityLabel("Loading earlier notes")
    }
  }

  /// The parent's author: the loaded note above when there is one, otherwise
  /// the author recorded in the reply tag.
  private static func replyingToPublicKey(for item: ThreadItem, above: [ThreadItem]) -> String? {
    guard let parent = item.parent else { return nil }
    if let loadedParent = above.last, loadedParent.reference.canonicalKey == parent.canonicalKey {
      return loadedParent.publicKey
    }
    return parent.publicKey
  }

  @ViewBuilder
  private func repliesFooterView(_ footer: ThreadRepliesFooter) -> some View {
    switch footer {
    case .loadingInitial:
      ThreadEventSkeleton(count: 3)
    case .noRelays:
      ContentUnavailableView(
        "No Active Relays",
        systemImage: "network.slash",
        description: Text("Enable a relay to load replies.")
      )
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 16)
      .padding(.vertical, 28)
    case .noReplies:
      ContentUnavailableView(
        "No Replies",
        systemImage: "bubble.left",
        description: Text("Be the first to reply.")
      )
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 16)
      .padding(.vertical, 28)
    case .noRepliesFound:
      VStack(spacing: 12) {
        ContentUnavailableView(
          "No Replies Found",
          systemImage: "bubble.left",
          description: Text("There may be older replies on your relays.")
        )

        Button("Load Older Replies") {
          controller.loadOlderReplies()
        }
        .buttonStyle(.bordered)
      }
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 16)
      .padding(.vertical, 28)
    case .loadingOlder:
      ThreadEventSkeleton(count: 1)
    case .failed(let errorMessage):
      VStack(spacing: 10) {
        Text(errorMessage)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)

        Button("Try Again") {
          controller.retry()
        }
        .buttonStyle(.bordered)
      }
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 16)
      .padding(.vertical, 16)
    case .more:
      ThreadEventSkeleton(count: 1)
        .opacity(0.55)
        .accessibilityHidden(true)
    case .end:
      EmptyView()
    }
  }

  private func externalTargetHeader(query: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Image(systemName: "link")
        .font(.title2)
        .foregroundStyle(.secondary)

      Text("Comments")
        .font(.headline)

      Text(query)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(3)
        .textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var replyComposer: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let publishError {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          Text(publishError)
            .font(.caption)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)

          if failedEvent != nil {
            Button("Retry") {
              retryFailedPublish()
            }
            .font(.caption.weight(.semibold))
          }
        }
      }

      if !attachments.isEmpty {
        ComposerAttachmentStrip(
          attachments: $attachments,
          isInteractionDisabled: isPosting,
          onRemove: { id in
            ComposerAttachmentCollection.remove(id: id, from: &attachments)
          }
        )
      }

      if let postingStatus {
        Text(postingStatus)
          .font(.caption)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 4)
      }

      HStack(alignment: .bottom, spacing: 10) {
        ComposerAttachmentPickerButton(
          attachments: $attachments,
          isImporting: $isImportingAttachments,
          labelStyle: .plus,
          isDisabled: isPosting,
          onError: { publishError = $0 }
        )

        HStack(alignment: .bottom, spacing: 10) {
          TextField(composerPlaceholder, text: $draftText, axis: .vertical)
            .textFieldStyle(.plain)
            .textInputAutocapitalization(.sentences)
            .lineLimit(1...5)
            .padding(.leading, 14)
            .padding(.top, 10)
            .padding(.bottom, 12)

          Button {
            postTask?.cancel()
            postTask = Task {
              await postReply()
            }
          } label: {
            Image(systemName: "arrow.up.circle.fill")
              .font(.system(size: 30, weight: .semibold))
              .frame(width: 34, height: 34)
              .symbolEffect(.pulse, isActive: isPosting)
          }
          .buttonStyle(.plain)
          .foregroundStyle(canPost ? Color.accentColor : Color.secondary)
          .disabled(!canPost)
          .accessibilityLabel("Send Reply")
          .padding(.trailing, 5)
          .padding(.vertical, 5)
        }
        .glassEffect(.regular.interactive(), in: Capsule())
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 10)
    .padding(.bottom, 12)
  }

  private var navigationTitle: String {
    controller.target.focused.canonicalKey == controller.target.root.canonicalKey
      ? "Post"
      : "Reply"
  }

  private var composerPlaceholder: String {
    guard let name = controller.focusedItem?.publicKey else { return "Write a reply" }
    let display = bech32_pubkey(name)?.accordionString(index: 6)
      ?? name.accordionString(index: 6)
    return "Reply to \(display)"
  }

  private var trimmedDraftText: String {
    draftText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var canPost: Bool {
    canShowComposer
      && (keyManager.selectedPublicKeyHex.map { contentSafety.canPublish(as: $0) } ?? true)
      && (!trimmedDraftText.isEmpty || !attachments.isEmpty)
      && !isPosting
      && !isImportingAttachments
  }

  private var canShowComposer: Bool {
    guard let focusedItem = controller.focusedItem else {
      return controller.target.focused.eventID == nil
    }

    return !contentSafety.isBlocked(focusedItem.publicKey)
      && !contentSafety.isEventHidden(focusedItem.id)
  }

  /// The direct replies with the conversation under each, as a tree; a
  /// divider closes each top-level branch.
  private var replyRows: [ThreadRow] {
    let nodes = controller.replyTree { reply in
      !contentSafety.shouldHide(eventID: reply.id, authorPublicKey: reply.publicKey)
    }
    return nodes.indices.map { index in
      let next = nodes.index(after: index)
      return ThreadRow.reply(nodes[index], endsGroup: next == nodes.endIndex || nodes[next].depth == 0)
    }
  }

  private var visibleReplies: [ThreadItem] {
    controller.directReplies.filter { reply in
      !contentSafety.shouldHide(
        eventID: reply.id,
        authorPublicKey: reply.publicKey
      )
    }
  }

  private var activeRelayURLs: [URL] {
    nostrData.storedRelays.activeRelayAddresses.compactMap(URL.init(string:))
  }

  private var replyRelayURLs: [URL] {
    ThreadPublishRelayResolver.resolve(
      localRelayAddresses: nostrData.storedRelays.activeRelayAddresses,
      target: controller.target
    )
  }

  private func unblock(_ publicKey: String) {
    guard contentSafety.unblock(publicKey) else { return }

    NostrModerationService().reconcileAndPublishMuteList(
      mutation: .unblock(publicKey),
      localBlockedPublicKeys: contentSafety.blockedPublicKeys,
      privateKeyHex: keyManager.selectedPrivateKeyHex,
      nostrData: nostrData,
      relayURLs: activeRelayURLs
    ) { result in
      switch result {
      case .completed(let acceptedRelayCount, _):
        EfimerousManager.shared.showMessage(
          acceptedRelayCount > 0 ? "Account unblocked" : "Unblocked on this device"
        )
      case .notAttempted, .couldNotCreateEvent, .remoteMuteListUnavailable:
        EfimerousManager.shared.showMessage("Unblocked on this device")
      }
    }
  }

  @MainActor
  private func postReply() async {
    guard canPost else { return }
    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else {
      eventPresenter.sheet = .keyGenerator
      return
    }
    guard !replyRelayURLs.isEmpty else {
      publishError = "Enable at least one relay before replying."
      return
    }
    let trimmedReply = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedReply.isEmpty, !TextNoteFeedPolicy.accepts(content: trimmedReply) {
      publishError = TextNoteFeedPolicy.rejectedContentMessage
      return
    }
    guard let repository else { return }

    defer { postTask = nil }

    do {
      isPosting = true
      publishError = nil
      failedEvent = nil
      let uploadedAttachments = try await uploadReplyAttachments(
        privateKeyHex: privateKeyHex
      )
      let content = composedReplyContent(with: uploadedAttachments)
      let mediaMetadata = uploadedAttachments.map(\.metadataTags)
      let strategy = ThreadProtocolStrategies.strategy(for: controller.target)
      let baseDraft = try strategy.makeReplyDraft(
        content: content,
        target: controller.target,
        parseProfileMentions: true
      )
      let draft = addingMediaMetadata(mediaMetadata, to: baseDraft)
      let event = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)
      let fallbackEvent: PostEventContent?

      if draft.nips.contains(.nip27) {
        let fallbackBaseDraft = try strategy.makeReplyDraft(
          content: content,
          target: controller.target,
          parseProfileMentions: false
        )
        let fallbackDraft = addingMediaMetadata(mediaMetadata, to: fallbackBaseDraft)
        fallbackEvent = try PostEventContent(privateKeyHex: privateKeyHex, draft: fallbackDraft)
      } else {
        fallbackEvent = nil
      }

      guard let optimisticItem = ThreadItem(event: event.event) else {
        throw ThreadProtocolValidationError.unsupportedTarget
      }

      controller.registerPublishedReply(optimisticItem)
      draftText = ""
      postingStatus = "Publishing"
      ComposerAttachmentCollection.cleanup(&attachments)
      publish(
        event,
        fallbackEvent: fallbackEvent,
        optimisticEventID: optimisticItem.id,
        repository: repository
      )
    } catch is CancellationError {
      ComposerAttachmentCollection.cleanup(&attachments)
      isPosting = false
      postingStatus = nil
    } catch {
      isPosting = false
      postingStatus = nil
      publishError = userFacingErrorMessage(error)
    }
  }

  @MainActor
  private func uploadReplyAttachments(
    privateKeyHex: String
  ) async throws -> [FileCloudUploadResult] {
    guard !attachments.isEmpty else { return [] }
    guard let provider = fileCloudProviders.selectedProvider else {
      throw FileCloudUploadError.noProvider
    }

    let attemptID = MediaUploadDebug.makeAttemptID()
    var results: [FileCloudUploadResult] = []
    results.reserveCapacity(attachments.count)

    for index in attachments.indices {
      if let uploaded = attachments[index].uploadResult {
        results.append(uploaded)
        continue
      }

      let attachment = attachments[index]
      guard MediaUploadPolicy.supports(attachment.kind, provider: provider) else {
        throw ComposerAttachmentError.providerDoesNotSupport(
          provider.title,
          attachment.kindLabel
        )
      }

      postingStatus = attachments.count == 1
        ? "Preparing \(attachment.kindLabel.lowercased())"
        : "Preparing \(index + 1) of \(attachments.count)"
      let prepared = try await ComposerAttachmentProcessor.prepare(
        attachment,
        fullQuality: fileCloudProviders.usesFullQualityUploads
      )

      do {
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
      } catch {
        if let disposableURL = prepared.disposableURL {
          ComposerAttachmentFileStore.remove(disposableURL)
        }
        throw error
      }

      if let disposableURL = prepared.disposableURL {
        ComposerAttachmentFileStore.remove(disposableURL)
      }
    }

    return results
  }

  private func composedReplyContent(
    with uploadedAttachments: [FileCloudUploadResult]
  ) -> String {
    let attachmentURLs = uploadedAttachments.map { $0.url.absoluteString }
    guard !trimmedDraftText.isEmpty else {
      return attachmentURLs.joined(separator: "\n")
    }
    guard !attachmentURLs.isEmpty else { return trimmedDraftText }
    return ([trimmedDraftText] + attachmentURLs).joined(separator: "\n\n")
  }

  private func addingMediaMetadata(
    _ metadata: [[[String]]],
    to draft: NostrWriteEventDraft
  ) -> NostrWriteEventDraft {
    guard !metadata.isEmpty else { return draft }
    return NostrWriteEventDraft(
      kind: draft.kind,
      tags: draft.tags + metadata.map(NIP92.imetaTag),
      content: draft.content,
      nips: draft.nips.union([.nip92])
    )
  }

  private func retryFailedPublish() {
    guard let failedEvent, let repository, !replyRelayURLs.isEmpty else { return }
    isPosting = true
    publishError = nil
    self.failedEvent = nil
    publish(
      failedEvent,
      fallbackEvent: nil,
      optimisticEventID: failedEvent.event.id,
      repository: repository
    )
  }

  private func publish(
    _ event: PostEventContent,
    fallbackEvent: PostEventContent?,
    optimisticEventID: String,
    repository: NostrThreadRepository
  ) {
    let relayURLs = replyRelayURLs
    var completedCount = 0
    var failedCount = 0
    var didPersist = false
    var firstFailure: String?

    print(
      "[ThreadPublish] SEND event=\(event.event.id.prefix(8)) kind=\(event.event.kind.integerValue) tags=\(event.event.tags.count) relays=\(relayURLs.count)"
    )

    for relayURL in relayURLs {
      event.sendToNostr(relayUrl: relayURL, contentSafety: contentSafety) { result in
        DispatchQueue.main.async {
          completedCount += 1
          switch result {
          case .success:
            print(
              "[ThreadPublish] ACCEPT event=\(event.event.id.prefix(8)) relay=\(relayURL.absoluteString)"
            )
            if !didPersist {
              didPersist = repository.persistPublishedEvent(event.event) != nil
            }
          case .failure(let error):
            failedCount += 1
            firstFailure = firstFailure ?? shortErrorMessage(error)
            print(
              "[ThreadPublish] REJECT event=\(event.event.id.prefix(8)) relay=\(relayURL.absoluteString) reason=\(shortErrorMessage(error))"
            )
          }

          guard completedCount == relayURLs.count else { return }

          if failedCount == relayURLs.count, let fallbackEvent,
            let fallbackItem = ThreadItem(event: fallbackEvent.event)
          {
            controller.replacePublishedReply(eventID: optimisticEventID, with: fallbackItem)
            publish(
              fallbackEvent,
              fallbackEvent: nil,
              optimisticEventID: fallbackItem.id,
              repository: repository
            )
            return
          }

          isPosting = false
          postingStatus = nil
          if failedCount == relayURLs.count {
            failedEvent = event
            publishError = firstFailure ?? "No relay accepted this reply."
          } else if !didPersist {
            publishError = "Reply sent, but it could not be cached on this device."
          } else {
            publishError = nil
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
          }
        }
      }
    }
  }

  private func shortErrorMessage(_ error: Error) -> String {
    let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !message.isEmpty else { return "Could not send reply." }
    guard message.count > 160 else { return message }
    return "\(message.prefix(160))..."
  }

  private func userFacingErrorMessage(_ error: Error) -> String {
    if let uploadError = error as? FileCloudUploadError {
      return uploadError.userMessage
    }
    return shortErrorMessage(error)
  }
}

/// Everything the focused post's cell reads, so it is reconfigured whenever
/// one of these changes.
/// The notes above the focused one. Part of the header value so the list
/// redraws the header when they arrive.
private struct ThreadConversationAbove: Equatable {
  var ancestors: [ThreadItem] = []
  var isLoading = false
  var earlierReference: ThreadReference?

  var isEmpty: Bool { ancestors.isEmpty && !isLoading && earlierReference == nil }
}

private enum ThreadRow: Identifiable, Equatable {
  case focused(ThreadItem, replyingTo: String?)
  case reply(ThreadReplyTree.Node, endsGroup: Bool)

  var id: String {
    switch self {
    case .focused(let item, _): "focused:\(item.id)"
    case .reply(let node, _): node.item.id
    }
  }
}

/// The branch lines of a reply tree row. Each parent's line drops from
/// its avatar and curves into each
/// reply's avatar; it runs on past a reply only while later siblings
/// follow, and the lines of ancestors' later siblings pass by on the left.
/// Below `maximumIndentedDepth` replies stop indenting and continue as a
/// straight chain from avatar to avatar.
private struct ThreadTreeConnectors: View {
  static let step: CGFloat = 30
  static let maximumIndentedDepth = 3
  /// Matches EventView: rows start at 16pt, the avatar's 48pt frame is at
  /// the top, the drawn circle inset by 2pt.
  private static let leadingMargin: CGFloat = 16
  private static let avatarFrame: CGFloat = 48
  private static let avatarInset: CGFloat = 2
  private static let lineWidth: CGFloat = 2
  private static let cornerRadius: CGFloat = 8

  let node: ThreadReplyTree.Node

  static func indent(_ depth: Int) -> CGFloat {
    CGFloat(min(depth, maximumIndentedDepth)) * step
  }

  /// The x of the line joining the replies of a note at `depth`: that
  /// note's avatar center.
  private static func branchX(_ depth: Int) -> CGFloat {
    leadingMargin + indent(depth) + avatarFrame / 2
  }

  var body: some View {
    Canvas { context, size in
      var path = Path()
      let depth = node.depth

      // Later siblings of ancestors below: their parents' lines pass by.
      for (offset, continues) in node.ancestorsContinue.enumerated() where continues {
        let ancestorDepth = offset + 1
        guard ancestorDepth <= Self.maximumIndentedDepth else { continue }
        let x = Self.branchX(ancestorDepth - 1)
        path.move(to: CGPoint(x: x, y: 0))
        path.addLine(to: CGPoint(x: x, y: size.height))
      }

      // This reply's elbow from its parent's line into its avatar.
      if depth >= 1, depth <= Self.maximumIndentedDepth {
        let x = Self.branchX(depth - 1)
        let centerY = Self.avatarFrame / 2
        let avatarLeft = Self.leadingMargin + Self.indent(depth) + Self.avatarInset
        path.move(to: CGPoint(x: x, y: 0))
        path.addLine(to: CGPoint(x: x, y: centerY - Self.cornerRadius))
        path.addQuadCurve(
          to: CGPoint(x: x + Self.cornerRadius, y: centerY),
          control: CGPoint(x: x, y: centerY)
        )
        path.addLine(to: CGPoint(x: avatarLeft, y: centerY))
        if !node.isLastSibling {
          path.move(to: CGPoint(x: x, y: centerY - Self.cornerRadius))
          path.addLine(to: CGPoint(x: x, y: size.height))
        }
      }

      // The line down to this reply's own replies, to the row's bottom edge
      // where the next row's elbow (or, past the indent limit, avatar) starts.
      if node.hasReplies {
        let x = Self.branchX(depth)
        path.move(to: CGPoint(x: x, y: Self.avatarFrame + 4))
        path.addLine(to: CGPoint(x: x, y: size.height))
      }

      context.stroke(
        path,
        with: .color(Color(uiColor: .separator)),
        style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round)
      )
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

private enum ThreadFocusState: Equatable {
  case item(ThreadItem, above: ThreadConversationAbove)
  case blocked(publicKey: String)
  case hidden(eventID: String)
  case loading
  case external(query: String)
  case unavailable(canRetry: Bool)
}

private enum ThreadRepliesFooter: Equatable {
  case loadingInitial
  case noRelays
  case noReplies
  case noRepliesFound
  case loadingOlder
  case failed(String)
  case more
  case end
}

private struct ThreadEventSkeleton: View {
  let count: Int

  var body: some View {
    ForEach(0..<count, id: \.self) { _ in
      HStack(alignment: .top, spacing: 12) {
        Circle()
          .fill(SkeletonTone.strong)
          .frame(width: 44, height: 44)

        VStack(alignment: .leading, spacing: 10) {
          Capsule()
            .fill(SkeletonTone.strong)
            .frame(width: 132, height: 14)

          Capsule()
            .fill(SkeletonTone.medium)
            .frame(maxWidth: .infinity, minHeight: 13, maxHeight: 13)

          Capsule()
            .fill(SkeletonTone.soft)
            .frame(maxWidth: 230, minHeight: 13, maxHeight: 13)
        }
      }
      .skeletonShimmer()
      .padding(.horizontal, 16)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Loading")

      Divider()
    }
  }
}
