import Foundation
import MetricKit

/// Persists the system's production CPU and hang diagnostics so a support build
/// can inspect what happened without continuously sampling the user's device.
final class PerformanceDiagnostics: NSObject, MXMetricManagerSubscriber {
  static let shared = PerformanceDiagnostics()

  private struct Report: Sendable {
    let name: String
    let data: Data
  }

  private let stateLock = NSLock()
  private let fileQueue = DispatchQueue(label: "com.logicomnipresence.a.performance-diagnostics")
  private var isStarted = false

  private override init() {
    super.init()
  }

  func start() {
    stateLock.lock()
    guard !isStarted else {
      stateLock.unlock()
      return
    }
    isStarted = true
    stateLock.unlock()

    let manager = MXMetricManager.shared
    manager.add(self)
    persist(manager.pastDiagnosticPayloads)
  }

  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    persist(payloads)
  }

  private func persist(_ payloads: [MXDiagnosticPayload]) {
    let reports = payloads.compactMap { payload -> Report? in
      let hasCPUException = !(payload.cpuExceptionDiagnostics?.isEmpty ?? true)
      let hasHang = !(payload.hangDiagnostics?.isEmpty ?? true)
      guard hasCPUException || hasHang else { return nil }

      let startedAt = Int(payload.timeStampBegin.timeIntervalSince1970)
      let endedAt = Int(payload.timeStampEnd.timeIntervalSince1970)
      return Report(
        name: "performance-\(startedAt)-\(endedAt).json",
        data: payload.jsonRepresentation()
      )
    }
    guard !reports.isEmpty else { return }

    fileQueue.async { [reports] in
      Self.write(reports)
    }
  }

  private static func write(_ reports: [Report]) {
    let fileManager = FileManager.default
    guard
      let applicationSupport = try? fileManager.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
      )
    else { return }

    let directory = applicationSupport.appendingPathComponent(
      "PerformanceDiagnostics",
      isDirectory: true
    )

    do {
      try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
      for report in reports {
        let destination = directory.appendingPathComponent(report.name)
        try report.data.write(to: destination, options: .atomic)
        try? fileManager.setAttributes(
          [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
          ofItemAtPath: destination.path
        )
      }
      prune(directory: directory, fileManager: fileManager)
    } catch {
      #if DEBUG
        print("[PerformanceDiagnostics] Could not persist diagnostics: \(error)")
      #endif
    }
  }

  /// Keep diagnostics useful but bounded: at most eight reports and 5 MB total.
  private static func prune(directory: URL, fileManager: FileManager) {
    let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
    guard
      var files = try? fileManager.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: Array(keys),
        options: [.skipsHiddenFiles]
      )
    else { return }

    files.sort {
      let lhs = try? $0.resourceValues(forKeys: keys).contentModificationDate
      let rhs = try? $1.resourceValues(forKeys: keys).contentModificationDate
      return (lhs ?? .distantPast) > (rhs ?? .distantPast)
    }

    var retainedBytes = 0
    for (index, file) in files.enumerated() {
      let size = (try? file.resourceValues(forKeys: keys).fileSize) ?? 0
      let exceedsCount = index >= 8
      let exceedsBytes = retainedBytes + size > 5 * 1_024 * 1_024
      if exceedsCount || exceedsBytes {
        try? fileManager.removeItem(at: file)
      } else {
        retainedBytes += size
      }
    }
  }
}
