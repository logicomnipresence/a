// a

import SwiftUI

// MARK: - Posting On View

struct PostingOn: View {

  @ObservedObject private var storedRelays = NostrData.shared.storedRelays
  @Binding var selectedOptions: Set<String>
  @Binding var contentWarning: ComposerContentWarning
  @EnvironmentObject private var coordinator: Coordinator
  @State private var isRelaySelectionExpanded = false

  var body: some View {

    let options: [String] = storedRelays.activeRelayAddresses
    VStack(alignment: .leading, spacing: 12) {

      DisclosureGroup(isExpanded: $isRelaySelectionExpanded) {
        let selectedRelayCount = options.filter(selectedOptions.contains).count
        let areAllRelaysSelected = !options.isEmpty && selectedRelayCount == options.count

        HStack {
          Spacer()
          Button {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7, blendDuration: 0.2)) {
              if areAllRelaysSelected {
                selectedOptions.removeAll()
              } else {
                selectedOptions = Set(options)
              }
            }
          } label: {
            Text(areAllRelaysSelected ? "Deselect All" : "Select All").bold()
          }
          .disabled(options.isEmpty)
        }
        .padding(.top, 8)
        ScrollView {
          relayOptions(options)
        }
        .frame(maxHeight: 180)
      } label: {
        VStack(alignment: .leading, spacing: 2) {
          Text("Posting on")
            .font(.subheadline.weight(.semibold))
          Text(relaySelectionSummary(
            selected: options.filter(selectedOptions.contains).count,
            total: options.count
          ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
      }
      contentWarningControl
    }
    .onAppear {
      storedRelays.loadData()
      if selectedOptions.isEmpty {
        selectedOptions = Set(storedRelays.activeRelayAddresses)
      }
    }
  }

  private func relayOptions(_ options: [String]) -> some View {
    WrappingHStack(horizontalSpacing: 12) {
      ForEach(options, id: \.self) { option in
        Button(action: {
          withAnimation(.spring(response: 0.2, dampingFraction: 0.7, blendDuration: 0.2)) {
            if selectedOptions.contains(option) {
              selectedOptions.remove(option)
            } else {
              selectedOptions.insert(option)
            }
          }
        }) {
          HStack {
            let trimmedUrlString = option.replacingOccurrences(of: "wss://", with: "")
            Text(trimmedUrlString)
              .font(.subheadline)
              .padding(.horizontal, 5)
              .foregroundColor(selectedOptions.contains(option) ? Color.primary : Color.gray)
            ZStack {
              if selectedOptions.contains(option) {
                Image(systemName: "checkmark.circle.fill")
              }
            }
          }
        }
        .padding(5)
        .background(.thinMaterial)
        .clipShape(Capsule())
      }
    }
  }

  private func relaySelectionSummary(selected: Int, total: Int) -> String {
    guard total > 0 else { return "No relays available" }
    let relayLabel = total == 1 ? "relay" : "relays"
    return "\(selected) of \(total) \(relayLabel) selected"
  }

  private var contentWarningControl: some View {
    VStack(alignment: .leading, spacing: 8) {
      Picker("Content warning", selection: $contentWarning) {
        ForEach(ComposerContentWarning.allCases) { warning in
          Text(warning.rawValue).tag(warning)
        }
      }
      .pickerStyle(.menu)
      .tint(coordinator.accentColorSwitcher)

      if let error = contentWarning.publicationError {
        Text(error)
          .font(.caption)
          .foregroundStyle(.red)
      }
    }
  }
}
