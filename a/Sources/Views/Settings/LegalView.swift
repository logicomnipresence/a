// a

import SwiftUI

struct LegalSection: Hashable, Sendable {
  let title: String
  let paragraphs: [String]
}

enum AppLegalDocument: String, CaseIterable, Hashable, Identifiable, Sendable {
  case privacy
  case privacyChoices
  case communityStandards
  case terms
  case security
  case support

  static let documentVersion = "1.0"
  static let lastUpdated = "September 5, 2026"

  var id: String { rawValue }

  var title: String {
    switch self {
    case .privacy: return "Privacy Policy"
    case .privacyChoices: return "Privacy Choices"
    case .communityStandards: return "Community Standards"
    case .terms: return "Terms of Use"
    case .security: return "Security"
    case .support: return "Support"
    }
  }

  var systemImage: String {
    switch self {
    case .privacy: return "hand.raised"
    case .privacyChoices: return "slider.horizontal.3"
    case .communityStandards: return "person.2"
    case .terms: return "doc.text"
    case .security: return "lock.shield"
    case .support: return "questionmark.circle"
    }
  }

  var summary: String {
    switch self {
    case .privacy: return "How local data, direct network traffic, and private reports are handled."
    case .privacyChoices: return "Controls for local data, identities, providers, and caches."
    case .communityStandards: return "Rules for participating safely through a."
    case .terms: return "Responsibilities and limits when using this client."
    case .security: return "On-device credentials, authentication, and recovery limits."
    case .support: return "Product help and safety-reporting channels."
    }
  }

  var publicURL: URL? {
    let path: String
    switch self {
    case .privacy: path = "privacy"
    case .privacyChoices: path = "privacy#choices"
    case .communityStandards: path = "community-standards"
    case .terms: path = "terms"
    case .security: path = "privacy#security"
    case .support: path = "support"
    }

    return URL(string: "https://a.logicomnipresence.com/\(path)")
  }

  var sections: [LegalSection] {
    switch self {
    case .privacy:
      return privacySections
    case .privacyChoices:
      return privacyChoiceSections
    case .communityStandards:
      return communitySections
    case .terms:
      return termsSections
    case .security:
      return securitySections
    case .support:
      return supportSections
    }
  }

  private var privacySections: [LegalSection] {
    [
      LegalSection(
        title: "Overview",
        paragraphs: [
          "a social media is a non-custodial client for decentralized social networks. Logic Omnipresence does not operate the independent networks you choose and does not receive your private identity credential.",
          "This policy describes the data handled by the app on your device and the network requests the app makes on your behalf."
        ]
      ),
      LegalSection(
        title: "On Your Device",
        paragraphs: [
          "Saved signing credentials are stored in the iOS Keychain. Public identity information, preferences, blocked accounts, messages, and a bounded cache of network content may be stored locally so the app can work.",
          "The app currently includes no advertising, cross-app tracking, or developer analytics."
        ]
      ),
      LegalSection(
        title: "Selected Providers",
        paragraphs: [
          "Your device connects directly to the network providers you enable. Depending on the supported protocol, they may receive public identities, content identifiers, subscription filters, signed content, encrypted message envelopes, and ordinary network information such as your IP address.",
          "Each provider is independently operated and may retain or redistribute content under its own rules. Review a provider's policy before using it."
        ]
      ),
      LegalSection(
        title: "Linked Services",
        paragraphs: [
          "Loading avatars, attachments, link previews, or identity verification contacts the relevant media host, website, or verification domain directly. Those services receive the ordinary network information needed to answer the request.",
          "Attachments are not downloaded until permitted by your media-safety settings. General content warnings are hidden by default. NSFW content and unrecognized warnings remain unavailable in the App Store build."
        ]
      ),
      LegalSection(
        title: "Reports and Safety",
        paragraphs: [
          "Reporting hides the item or blocks the account locally. When the moderation service is configured, public Nostr reports are also delivered to Logic's safety team. Report to a sends a signed report privately without publishing it to relays. In-app reports include your public key, selected target, context, and available signed evidence and relay hints. Private keys are never transmitted. Personal blocking is scoped to the active identity; platform safety restrictions apply throughout the app.",
          "Official safety notices are signed and encrypted on the principal safety account's device and delivered through Logic's authenticated HTTP inbox. The app checks it while active and caches messages locally. Logic and Cloudflare store recipient public keys, encrypted envelopes, the underlying case decision, notice text and delivery records. This inbox is separate from your selected Nostr relays. Private signing credentials are never uploaded.",
          "Never include a private identity credential or confidential information in a report or support request."
        ]
      ),
      LegalSection(
        title: "Retention and Deletion",
        paragraphs: [
          "You can clear cached content, remove a credential, delete local identity data, or remove network providers from Settings. These are separate actions with different effects.",
          "Deleting local data cannot delete copies already held by providers, recipients, screenshots, backups, or other clients. Network deletion requests are best effort and do not guarantee removal."
        ]
      )
    ]
  }

  private var privacyChoiceSections: [LegalSection] {
    [
      LegalSection(
        title: "Relays",
        paragraphs: [
          "You choose which network providers are enabled. Disabling or deleting one stops new connections from this app but does not erase data that provider already received."
        ]
      ),
      LegalSection(
        title: "Local Content",
        paragraphs: [
          "Clear Image Cache removes downloaded image data. Wipe Local Data removes cached network content and app logs while preserving saved credentials and provider choices."
        ]
      ),
      LegalSection(
        title: "Identities",
        paragraphs: [
          "Removing a credential deletes it from this device. Delete Local Identity Data removes state owned by one identity. Neither action guarantees deletion from network providers or other devices.",
          "Keep an independent backup before removing a private credential if you may need the identity again. Logic Omnipresence cannot recover it."
        ]
      ),
      LegalSection(
        title: "Safety Controls",
        paragraphs: [
          "Blocked accounts and hidden posts can be reviewed under Settings > Safety. Unblocking or restoring an item only changes this device's local presentation and does not endorse or republish it."
        ]
      )
    ]
  }

  private var communitySections: [LegalSection] {
    [
      LegalSection(
        title: "Safety First",
        paragraphs: [
          "Do not use a to create, promote, request, or distribute child sexual abuse material, sexual exploitation, credible threats, terrorism, human trafficking, or other illegal content."
        ]
      ),
      LegalSection(
        title: "Respect People",
        paragraphs: [
          "Do not harass, bully, stalk, dox, threaten, impersonate, or encourage targeted abuse. Do not share another person's sensitive personal information without a lawful basis and their permission."
        ]
      ),
      LegalSection(
        title: "Protect the Network",
        paragraphs: [
          "Do not distribute malware, phishing, fraud, scams, deceptive impersonation, unsolicited bulk content, or tools intended to compromise another person or service."
        ]
      ),
      LegalSection(
        title: "Sensitive Content",
        paragraphs: [
          "General content warnings, including spoilers, strong language, non-graphic violence, and distressing themes, are hidden by default and can be managed in Settings. NSFW content and unrecognized warnings remain unavailable. Nudity, explicit sexual content, and graphic violence are not permitted. Users must not evade safety controls."
        ]
      ),
      LegalSection(
        title: "Reporting and Blocking",
        paragraphs: [
          "Use Report on content or a profile when it violates these standards. The item is hidden or the account is blocked locally immediately. Where supported, signed identities may separately publish interoperable reports and synchronize blocks.",
          "For urgent safety concerns or an appeal, use the channel listed in Support. Do not use a for emergency services."
        ]
      ),
      LegalSection(
        title: "Independent Networks",
        paragraphs: [
          "Logic Omnipresence can control what a displays, but cannot remove every copy from an independent network. Network providers may apply additional rules or decline requests."
        ]
      )
    ]
  }

  private var termsSections: [LegalSection] {
    [
      LegalSection(
        title: "Using a",
        paragraphs: [
          "a is software that lets you connect directly to independently operated social networks. You must be at least 18 years old to use the App Store release and must follow these Terms and the Community Standards."
        ]
      ),
      LegalSection(
        title: "Your Identity",
        paragraphs: [
          "You control your social identity and are responsible for protecting its private credential. Anyone with that credential may be able to act as the identity. Logic Omnipresence cannot reset, recover, or revoke it."
        ]
      ),
      LegalSection(
        title: "Your Content",
        paragraphs: [
          "You are responsible for content you sign and publish. Only publish content you have the right to share, and do not use the app for unlawful, abusive, deceptive, or infringing activity."
        ]
      ),
      LegalSection(
        title: "Third-Party Services",
        paragraphs: [
          "Network providers, websites, media hosts, identity-verification domains, and other clients are third-party services. Logic Omnipresence does not control their availability, retention, moderation, or privacy practices."
        ]
      ),
      LegalSection(
        title: "Availability and Changes",
        paragraphs: [
          "The app may change to protect users, comply with law, maintain compatibility, or improve reliability. Features that depend on independent networks or third-party services may be delayed, rejected, or unavailable."
        ]
      ),
      LegalSection(
        title: "Network Limits",
        paragraphs: [
          "Removing local data or publishing a network deletion request does not guarantee deletion by every provider, recipient, backup, or third-party client. Message delivery and content publication are not guaranteed."
        ]
      )
    ]
  }

  private var securitySections: [LegalSection] {
    [
      LegalSection(
        title: "On-Device Credentials",
        paragraphs: [
          "Private identity credentials are stored in the iOS Keychain on this device and are not synchronized by a. Secret views and sensitive credential operations require system owner authentication."
        ]
      ),
      LegalSection(
        title: "Non-Custodial",
        paragraphs: [
          "Logic Omnipresence does not receive, hold, recover, or remotely control your private credential. Public-only identities contain no signing secret and cannot publish or decrypt direct messages."
        ]
      ),
      LegalSection(
        title: "Backups",
        paragraphs: [
          "A private credential controls the identity. Store any backup in a place you trust. If the only copy is lost or deleted, the identity cannot be recovered by Logic Omnipresence."
        ]
      ),
      LegalSection(
        title: "Reporting a Security Issue",
        paragraphs: [
          "Use the private channel identified on the public Support page. Do not include a private identity credential, decrypted direct message, or unrelated personal data in the first report."
        ]
      )
    ]
  }

  private var supportSections: [LegalSection] {
    [
      LegalSection(
        title: "Product Support",
        paragraphs: [
          "The public Support page contains the current monitored contact channel for product questions, privacy requests, safety concerns, and accessibility feedback."
        ]
      ),
      LegalSection(
        title: "Safety Reports",
        paragraphs: [
          "For content visible in the app, use the Report and Block actions first so the local protection is immediate. Include only the content identifier or public identity needed to investigate."
        ]
      ),
      LegalSection(
        title: "Emergencies",
        paragraphs: [
          "a is not an emergency or law-enforcement service. If someone is in immediate danger, contact the appropriate local emergency service."
        ]
      )
    ]
  }
}

struct AboutAndLegalView: View {
  var body: some View {
    List {
      Section {
        LabeledContent("App", value: "a social media")
        LabeledContent("Version", value: appVersion)
        LabeledContent("Developer", value: "Logic Omnipresence")
      } footer: {
        Text("A non-custodial social client. Your device connects directly to the networks you choose.")
      }

      Section("Safety") {
        NavigationLink(value: AppNavigation.Route.safety) {
          Label("Blocked & Hidden", systemImage: "hand.raised")
        }

        legalRow(.communityStandards)
      }

      Section("Privacy & Legal") {
        legalRow(.privacy)
        legalRow(.privacyChoices)
        legalRow(.security)
        legalRow(.terms)
      }

      Section("Help") {
        legalRow(.support)
      }

      Section("Contact Logic Omnipresence") {
        Text(AppSafetyContact.email)
          .font(.subheadline)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)

        if let emailURL = AppSafetyContact.emailURL {
          Link(destination: emailURL) {
            Label("Email Us", systemImage: "envelope")
          }
        }
      }
    }
    .navigationTitle("About & Legal")
    .navigationBarTitleDisplayMode(.inline)
  }

  private var appVersion: String {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

    switch (version, build) {
    case let (.some(version), .some(build)):
      return "\(version) (\(build))"
    case let (.some(version), .none):
      return version
    default:
      return "1.0"
    }
  }

  private func legalRow(_ document: AppLegalDocument) -> some View {
    NavigationLink(value: AppNavigation.Route.legal(document: document)) {
      Label(document.title, systemImage: document.systemImage)
    }
  }
}

struct LegalDocumentView: View {
  let document: AppLegalDocument

  var body: some View {
    List {
      Section {
        Text(document.summary)
          .foregroundStyle(.secondary)

        LabeledContent("Version", value: AppLegalDocument.documentVersion)
        LabeledContent("Last Updated", value: AppLegalDocument.lastUpdated)
      }

      if document == .support {
        Section {
          Text(AppSafetyContact.email)
            .textSelection(.enabled)
          if let reportURL = AppSafetyContact.reportURL() {
            Link(destination: reportURL) {
              Label("Email Safety Support", systemImage: "envelope")
            }
          }
        } header: {
          Text("Contact Logic Omnipresence")
        } footer: {
          Text("Include the event ID or public key and the reason for your report. Never send a private key. An email is sent only after you submit it in your email app.")
        }
      }

      ForEach(document.sections, id: \.title) { section in
        Section(section.title) {
          ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { _, paragraph in
            Text(paragraph)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }

      Section {
        if let publicURL = document.publicURL {
          Link(destination: publicURL) {
            Label("View Current Web Version", systemImage: "safari")
          }
        }
      } footer: {
        Text("The public version governs when it differs from this bundled copy.")
      }
    }
    .navigationTitle(document.title)
    .navigationBarTitleDisplayMode(.inline)
  }
}

#Preview("About & Legal") {
  NavigationStack {
    AboutAndLegalView()
      .navigationDestination(for: AppNavigation.Route.self) { route in
        if case .legal(let document) = route {
          LegalDocumentView(document: document)
        }
      }
  }
}
