// a

import Foundation

enum IncrementalTailPresentation {
  @discardableResult
  static func append<Item, ID: Hashable>(
    _ candidate: Item,
    id: (Item) -> ID,
    to visibleItems: inout [Item],
    visibleIDs: inout Set<ID>,
    belongsAfterTail: (Item, Item) -> Bool
  ) -> Bool {
    let candidateID = id(candidate)
    guard !visibleIDs.contains(candidateID) else { return false }

    if let tail = visibleItems.last {
      guard belongsAfterTail(candidate, tail) else { return false }
    }

    visibleIDs.insert(candidateID)
    visibleItems.append(candidate)
    return true
  }

  @discardableResult
  static func appendBatch<Item, ID: Hashable>(
    from candidates: inout [Item],
    limit: Int,
    id: (Item) -> ID,
    to visibleItems: inout [Item],
    visibleIDs: inout Set<ID>,
    belongsAfterTail: (Item, Item) -> Bool
  ) -> [Item] {
    guard limit > 0, !candidates.isEmpty else { return [] }

    var appendedItems: [Item] = []
    var processedCount = 0
    var tail = visibleItems.last

    for candidate in candidates {
      guard appendedItems.count < limit else { break }
      processedCount += 1

      let candidateID = id(candidate)
      guard !visibleIDs.contains(candidateID) else { continue }
      if let tail, !belongsAfterTail(candidate, tail) {
        continue
      }

      appendedItems.append(candidate)
      visibleIDs.insert(candidateID)
      tail = candidate
    }

    candidates.removeFirst(processedCount)
    visibleItems.append(contentsOf: appendedItems)
    return appendedItems
  }
}
