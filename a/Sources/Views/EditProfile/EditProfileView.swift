import Foundation
import NostrKit
import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct ProfileEditorAlert: Identifiable {
  let id = UUID()
  let title: String
  let message: String
}

struct EditProfileView: View {
  @EnvironmentObject private var contentSafety: ContentSafetyStore

  let publicKey: String

  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var keyManager: KeyManager
  @EnvironmentObject private var nostrData: NostrData
  @Query private var userProfiles: [RUserProfile]
  @ObservedObject private var fileCloudProviders = FileCloudProviderStore.shared

  @State private var usernameInput = ""
  @State private var aboutInput = ""
  @State private var nip05Input = ""
  @State private var pictureInput = ""
  @State private var selectedPhotoItem: PhotosPickerItem?
  @State private var selectedPhotoAttachment: ComposerAttachment?
  @State private var isSaving = false
  @State private var isImportingPhoto = false
  @State private var isCheckingNIP05 = false
  @State private var didEditFields = false
  @State private var saveStatus: String?
  @State private var profileAlert: ProfileEditorAlert?
  @State private var nip05CheckStatus: NIP05VerificationStatus?
  @State private var nip05CheckURL: URL?
  @State private var nip05CheckTask: Task<Void, Never>?
  @State private var photoImportTask: Task<Void, Never>?

  init(publicKey: String) {
    self.publicKey = publicKey

    let profilePublicKey = publicKey
    var descriptor = FetchDescriptor<RUserProfile>(
      predicate: #Predicate { $0.publicKey == profilePublicKey }
    )
    descriptor.fetchLimit = 1
    _userProfiles = Query(descriptor)
  }

  init(userProfile: RUserProfile) {
    self.init(publicKey: userProfile.publicKey)
  }

  var body: some View {
    Form {
      Section {
        HStack {
          Spacer()

          PhotosPicker(
            selection: $selectedPhotoItem,
            matching: .images,
            preferredItemEncoding: .current
          ) {
            profilePhotoPickerLabel
          }
          .buttonStyle(.plain)
          .disabled(isSaving || isImportingPhoto)

          Spacer()
        }

        if hasProfilePhoto {
          Button(role: .destructive) {
            removeProfilePhoto()
          } label: {
            Label("Remove Photo", systemImage: "trash")
          }
          .disabled(isSaving || isImportingPhoto)
        }
      } footer: {
        profilePhotoFooter
      }

      Section {
        HStack {
          Text("Name")
          TextField("name", text: usernameBinding)
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }

        VStack(alignment: .leading, spacing: 8) {
          Text("Description")
          TextField("About you", text: aboutBinding, axis: .vertical)
            .lineLimit(3...7)
        }
      } footer: {
        footerText
      }

      Section {
        HStack {
          Text("NIP-05")
          TextField("name@example.com", text: nip05Binding)
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .keyboardType(.emailAddress)
            .textContentType(.emailAddress)
            .autocorrectionDisabled()
        }

        if !normalizedNIP05.isEmpty {
          nip05VerificationRow
        }
      } footer: {
        nip05FooterText
      }
    }
    .disabled(isSaving)
    .navigationTitle("Edit Profile")
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden(isSaving)
    .toolbar {
      ToolbarItem(placement: .navigationBarTrailing) {
        Button {
          Task {
            await saveProfile()
          }
        } label: {
          if isSaving {
            ProgressView()
          } else {
            Text("Save")
          }
        }
        .disabled(!canSave)
      }
    }
    .onAppear {
      seedFieldsIfNeeded()
    }
    .onChange(of: userProfile.createdAt) { _, _ in
      seedFieldsIfNeeded()
    }
    .onChange(of: selectedPhotoItem) { _, item in
      guard let item else { return }

      photoImportTask?.cancel()
      photoImportTask = Task {
        await importProfilePhoto(item)
      }
    }
    .onDisappear {
      nip05CheckTask?.cancel()
      photoImportTask?.cancel()
      cleanupSelectedPhoto()
    }
    .interactiveDismissDisabled(isSaving || isImportingPhoto)
    .alert(item: $profileAlert) { alert in
      Alert(
        title: Text(alert.title),
        message: Text(alert.message),
        dismissButton: .default(Text("OK"))
      )
    }
  }

  private var userProfile: RUserProfile {
    userProfiles.first ?? RUserProfile.createEmpty(withPublicKey: publicKey)
  }

  private var usernameBinding: Binding<String> {
    Binding(
      get: { usernameInput },
      set: {
        usernameInput = $0
        didEditFields = true
      }
    )
  }

  private var aboutBinding: Binding<String> {
    Binding(
      get: { aboutInput },
      set: {
        aboutInput = $0
        didEditFields = true
      }
    )
  }

  private var nip05Binding: Binding<String> {
    Binding(
      get: { nip05Input },
      set: {
        nip05Input = $0
        didEditFields = true
        resetNIP05Check()
      }
    )
  }

  private var normalizedUsername: String {
    let trimmed = usernameInput.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
  }

  private var normalizedAbout: String {
    aboutInput.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var normalizedNIP05: String {
    let trimmed =
      nip05Input
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()

    guard !trimmed.isEmpty else { return "" }
    guard !trimmed.contains("@"), trimmed.contains(".") else {
      return trimmed
    }

    return "_@\(trimmed)"
  }

  private var normalizedPicture: String {
    pictureInput.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var parsedNIP05: NIP05? {
    NIP05.parse(normalizedNIP05)
  }

  private var usernameIsValid: Bool {
    normalizedUsername.isEmpty || normalizedUsername.isValidName()
  }

  private var nip05IsValid: Bool {
    normalizedNIP05.isEmpty || parsedNIP05 != nil
  }

  private var hasChanges: Bool {
    normalizedUsername != userProfile.name
      || normalizedAbout != userProfile.about
      || normalizedNIP05 != userProfile.nip05
      || normalizedPicture != userProfile.picture
      || selectedPhotoAttachment != nil
  }

  private var selectedSigningPublicKey: String? {
    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else { return nil }
    return privkey_to_pubkey(privkey: privateKeyHex)
  }

  private var canSignCurrentProfile: Bool {
    selectedSigningPublicKey == publicKey
  }

  private var canSave: Bool {
    usernameIsValid && nip05IsValid && hasChanges && canSignCurrentProfile && !isSaving
      && !isImportingPhoto
  }

  private var hasProfilePhoto: Bool {
    selectedPhotoAttachment != nil || !normalizedPicture.isEmpty
  }

  private var currentPictureURL: URL? {
    guard !normalizedPicture.isEmpty, let url = URL(string: normalizedPicture), url.scheme != nil
    else {
      return nil
    }
    return url
  }

  private var profilePhotoPickerLabel: some View {
    VStack(spacing: 8) {
      ZStack(alignment: .bottomTrailing) {
        profilePhotoPreview

        Image(systemName: "camera.fill")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(.primary)
          .frame(width: 32, height: 32)
          .background(.regularMaterial, in: Circle())
          .overlay {
            Circle()
              .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
          }
      }

      Text(hasProfilePhoto ? "Change Photo" : "Add Photo")
        .font(.subheadline)
        .foregroundStyle(.tint)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityLabel(hasProfilePhoto ? "Change Profile Photo" : "Add Profile Photo")
  }

  @ViewBuilder
  private var profilePhotoPreview: some View {
    ZStack {
      if let selectedPhotoAttachment {
        if let thumbnailData = selectedPhotoAttachment.thumbnailData,
          let image = UIImage(data: thumbnailData)
        {
          Image(uiImage: image)
            .resizable()
            .scaledToFill()
        } else {
          Image(systemName: "photo")
            .font(.system(size: 30, weight: .regular))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.secondary.opacity(0.08))
        }
      } else {
        AvatarView(
          publicKey: publicKey,
          url: currentPictureURL,
          size: 96,
          animatesFallbackEyes: false
        )
      }

      if isImportingPhoto {
        Color.black.opacity(0.22)
        ProgressView()
          .tint(.white)
      }
    }
    .frame(width: 96, height: 96)
    .clipShape(Circle())
  }

  @ViewBuilder
  private var profilePhotoFooter: some View {
    if let saveStatus {
      Text(saveStatus)
    } else if selectedPhotoAttachment != nil {
      if let provider = fileCloudProviders.selectedProvider {
        Text("Upload service: \(provider.title)")
      } else {
        Text("Select a media upload service in Settings before saving.")
      }
    }
  }

  @ViewBuilder
  private var footerText: some View {
    if !canSignCurrentProfile {
      Text("A private key is required to publish profile changes.")
    } else if !usernameIsValid {
      Text("Use letters, numbers, underscores, or hyphens.")
    }
  }

  @ViewBuilder
  private var nip05FooterText: some View {
    if !nip05IsValid {
      Text("Use name@domain.com, or domain.com to save _@domain.com.")
    } else {
      Text(
        "Your domain must return this public key from /.well-known/nostr.json. The badge appears after it validates."
      )
    }
  }

  @ViewBuilder
  private var nip05VerificationRow: some View {
    if !nip05IsValid {
      Label("Invalid identifier", systemImage: "exclamationmark.triangle")
        .foregroundStyle(.orange)
    } else {
      Button {
        checkNIP05()
      } label: {
        HStack {
          Label("Check Verification", systemImage: nip05VerificationSystemImage)
          Spacer()

          if isCheckingNIP05 {
            ProgressView()
          } else if let nip05CheckStatus {
            Text(nip05CheckStatusLabel(for: nip05CheckStatus))
              .foregroundStyle(nip05CheckStatus == .verified ? .green : .secondary)
          } else if let parsedNIP05 {
            Text(parsedNIP05.displayIdentifier)
              .foregroundStyle(.secondary)
          }
        }
      }
      .disabled(isCheckingNIP05)

      if let nip05CheckURL {
        Link(destination: nip05CheckURL) {
          Label("Proof URL", systemImage: "link")
        }
        .font(.subheadline)
      }
    }
  }

  private func seedFieldsIfNeeded() {
    guard !didEditFields else { return }

    usernameInput = userProfile.name
    aboutInput = userProfile.about
    nip05Input = userProfile.nip05
    pictureInput = userProfile.picture
  }

  @MainActor
  private func saveProfile() async {
    guard canSave else { return }

    guard let privateKeyHex = keyManager.selectedPrivateKeyHex else {
      EfimerousManager.shared.showMessage("Private key required")
      return
    }

    let relayUrls = selectedRelayURLs()
    guard !relayUrls.isEmpty else {
      EfimerousManager.shared.showMessage("Select at least one relay")
      return
    }

    do {
      isSaving = true
      let name = normalizedUsername
      let about = normalizedAbout
      let nip05 = normalizedNIP05
      let picture = try await resolvedPicture(privateKeyHex: privateKeyHex)
      saveStatus = "Publishing"
      let draft = NIP01.profileMetadata(
        name: name,
        about: about,
        picture: picture,
        // Not editable here, but republishing must not erase it everywhere else.
        banner: userProfile.banner,
        nip05: nip05,
        lud06: userProfile.lud06,
        lud16: userProfile.lud16
      )
      let profileEvent = try PostEventContent(privateKeyHex: privateKeyHex, draft: draft)

      await OwnedIdentityEventStore.shared.enqueue(profileEvent.event)

      publish(profileEvent, to: relayUrls)
    } catch is CancellationError {
      isSaving = false
      saveStatus = nil
    } catch {
      isSaving = false
      saveStatus = nil
      presentAlert(title: "Couldn't Save Profile", message: userFacingMessage(for: error))
    }
  }

  @MainActor
  private func resolvedPicture(privateKeyHex: String) async throws -> String {
    guard var attachment = selectedPhotoAttachment else { return normalizedPicture }
    if let uploaded = attachment.uploadResult {
      return uploaded.url.absoluteString
    }

    guard let provider = fileCloudProviders.selectedProvider else {
      throw FileCloudUploadError.noProvider
    }
    guard MediaUploadPolicy.supports(.image, provider: provider) else {
      throw ComposerAttachmentError.providerDoesNotSupport(provider.title, attachment.kindLabel)
    }

    let attemptID = MediaUploadDebug.makeAttemptID()
    saveStatus = "Preparing Photo"
    let prepared = try await ComposerAttachmentProcessor.prepare(
      attachment,
      fullQuality: false,
      maximumByteCount: MediaUploadPolicy.maximumProfileImageByteCount,
      optimizedImageLongEdge: MediaUploadPolicy.optimizedProfileImageLongEdge
    )
    defer {
      if let disposableURL = prepared.disposableURL {
        ComposerAttachmentFileStore.remove(disposableURL)
      }
    }

    saveStatus = "Uploading Photo"
    let uploaded = try await FileCloudUploader.upload(
      prepared.uploadFile,
      using: provider,
      privateKeyHex: privateKeyHex,
      attemptID: attemptID
    )
    attachment.uploadResult = uploaded
    selectedPhotoAttachment = attachment
    return uploaded.url.absoluteString
  }

  private func selectedRelayURLs() -> [URL] {
    NostrData.shared.storedRelays.activeRelayAddresses.compactMap { URL(string: $0) }
  }

  private func publish(_ profileEvent: PostEventContent, to relayUrls: [URL]) {
    var completedCount = 0
    var failedCount = 0
    var didPersistAcceptedEvent = false

    for relayUrl in relayUrls {
      profileEvent.sendToNostr(relayUrl: relayUrl, contentSafety: contentSafety) { result in
        Task { @MainActor in
          completedCount += 1

          switch result {
          case .success:
            if !didPersistAcceptedEvent {
              didPersistAcceptedEvent = nostrData.persistPublishedProfileMetadata(
                profileEvent.event)
            }
          case .failure:
            failedCount += 1
          }

          guard completedCount == relayUrls.count else { return }
          finishSaving(
            relayCount: relayUrls.count,
            failedCount: failedCount,
            didPersistAcceptedEvent: didPersistAcceptedEvent
          )
        }
      }
    }
  }

  @MainActor
  private func finishSaving(
    relayCount: Int,
    failedCount: Int,
    didPersistAcceptedEvent: Bool
  ) {
    isSaving = false
    saveStatus = nil

    guard failedCount < relayCount else {
      presentAlert(
        title: "Couldn't Save Profile",
        message: "No selected relay accepted the profile update."
      )
      return
    }

    if didPersistAcceptedEvent {
      EfimerousManager.shared.showMessage("Profile updated")
    } else {
      EfimerousManager.shared.showMessage("Profile saved. Sync pending")
    }

    didEditFields = false
    cleanupSelectedPhoto()
    dismiss()
  }

  @MainActor
  private func importProfilePhoto(_ item: PhotosPickerItem) async {
    isImportingPhoto = true
    var importedURL: URL?
    defer {
      isImportingPhoto = false
      selectedPhotoItem = nil
      photoImportTask = nil
    }

    do {
      guard
        let transferredFile = try await item.loadTransferable(
          type: ComposerTransferredFile.self
        )
      else {
        throw ComposerAttachmentError.couldNotPrepare("Photo")
      }
      importedURL = transferredFile.url
      try Task.checkCancellation()

      let suggestedType = item.supportedContentTypes.first { $0.conforms(to: .image) }
      let attachment = try await Task.detached(priority: .userInitiated) {
        try ComposerAttachment(
          sourceURL: transferredFile.url,
          suggestedContentType: suggestedType
        )
      }.value
      try Task.checkCancellation()

      guard attachment.kind == .image else {
        throw ComposerAttachmentError.couldNotPrepare("Photo")
      }

      cleanupSelectedPhoto()
      selectedPhotoAttachment = attachment
      didEditFields = true
      importedURL = nil
    } catch is CancellationError {
      if let importedURL {
        ComposerAttachmentFileStore.remove(importedURL)
      }
    } catch {
      if let importedURL {
        ComposerAttachmentFileStore.remove(importedURL)
      }
      presentAlert(title: "Couldn't Add Photo", message: userFacingMessage(for: error))
    }
  }

  @MainActor
  private func removeProfilePhoto() {
    cleanupSelectedPhoto()
    pictureInput = ""
    didEditFields = true
  }

  @MainActor
  private func cleanupSelectedPhoto() {
    guard let attachment = selectedPhotoAttachment else { return }
    ComposerAttachmentFileStore.remove(attachment.sourceURL)
    selectedPhotoAttachment = nil
  }

  private func userFacingMessage(for error: Error) -> String {
    if let uploadError = error as? FileCloudUploadError {
      return uploadError.userMessage
    }

    let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    return message.isEmpty ? "The profile could not be saved." : message
  }

  @MainActor
  private func presentAlert(title: String, message: String) {
    profileAlert = ProfileEditorAlert(title: title, message: message)
  }

  private var nip05VerificationSystemImage: String {
    switch nip05CheckStatus {
    case .verified:
      return "checkmark.seal.fill"
    case .invalid:
      return "xmark.seal"
    case .checking:
      return "checkmark.seal"
    case .unchecked, .none:
      return "checkmark.seal"
    }
  }

  private func nip05CheckStatusLabel(for status: NIP05VerificationStatus) -> String {
    switch status {
    case .verified:
      return "Verified"
    case .invalid:
      return "Not Found"
    case .checking:
      return "Checking"
    case .unchecked:
      return "Ready"
    }
  }

  private func resetNIP05Check() {
    nip05CheckTask?.cancel()
    nip05CheckTask = nil
    nip05CheckStatus = nil
    nip05CheckURL = parsedNIP05?.url
    isCheckingNIP05 = false
  }

  @MainActor
  private func checkNIP05() {
    guard let parsedNIP05 else { return }

    let identifier = normalizedNIP05
    nip05CheckTask?.cancel()
    isCheckingNIP05 = true
    nip05CheckStatus = .checking
    nip05CheckURL = parsedNIP05.url

    nip05CheckTask = Task {
      let result = await NIP05Verifier.verify(publicKey: publicKey, nip05: identifier)

      await MainActor.run {
        guard normalizedNIP05 == identifier else { return }

        isCheckingNIP05 = false
        nip05CheckStatus = result?.status ?? .invalid
        nip05CheckURL = result?.verificationURL ?? parsedNIP05.url

        if result?.isVerified == true {
          EfimerousManager.shared.showMessage("NIP-05 verified")
        } else {
          EfimerousManager.shared.showMessage("NIP-05 not configured yet")
        }
      }
    }
  }
}
