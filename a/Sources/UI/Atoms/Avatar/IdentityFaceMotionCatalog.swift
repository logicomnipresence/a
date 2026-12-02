import Foundation

struct IdentityFaceMotionCatalog: Codable, Equatable, Sendable {
  enum Category: String, Codable, CaseIterable, Sendable {
    case lateral
    case mixed
    case vertical
  }

  struct Curve: Codable, Equatable, Sendable {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double
  }

  struct Step: Codable, Equatable, Sendable {
    let x: Double
    let y: Double
    let durationScale: Double
    let holdScale: Double
    let curve: Curve
  }

  struct Gesture: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let weight: Double
    let steps: [Step]
  }

  struct Emotion: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let category: Category
    let weight: Double
    let gestures: [Gesture]
  }

  enum CatalogError: Error, Equatable {
    case resourceMissing(String)
    case unsupportedSchema(Int)
    case unsupportedIdentityVersion(Int)
    case invalidValue(String)
    case duplicateID(String)
  }

  let schemaVersion: Int
  let identityVersion: Int
  let eyeDiameterRatio: Double
  let emotions: [Emotion]

  static let v1: IdentityFaceMotionCatalog = {
    do {
      return try loadBundledV1()
    } catch {
      #if DEBUG
        print("IdentityFaceMotionCatalog: bundled v1 unavailable, using fallback: \(error)")
      #endif
      return fallbackV1
    }
  }()

  init(data: Data) throws {
    let decoded = try JSONDecoder().decode(Self.self, from: data)
    try decoded.validate()
    self = decoded
  }

  func emotion(id: String) -> Emotion? {
    emotions.first { $0.id == id }
  }

  func emotion(selector: UInt16) -> Emotion {
    weightedElement(in: emotions, selector: selector, weight: \.weight)
  }

  func gesture(in emotion: Emotion, selector: UInt16, cycle: Int) -> Gesture {
    let cycleValue = UInt16(truncatingIfNeeded: cycle)
    let mixedSelector = selector &+ (cycleValue &* 40_503) &+ 7_919
    return weightedElement(in: emotion.gestures, selector: mixedSelector, weight: \.weight)
  }

  static func loadBundledV1(bundle: Bundle? = nil) throws -> IdentityFaceMotionCatalog {
    let resourceName = "identity-face-v1"
    let sourceBundle = bundle ?? Bundle(for: IdentityFaceResourceToken.self)
    guard
      let url = sourceBundle.url(forResource: resourceName, withExtension: "json")
        ?? Bundle.main.url(forResource: resourceName, withExtension: "json")
    else {
      throw CatalogError.resourceMissing("\(resourceName).json")
    }

    return try IdentityFaceMotionCatalog(data: Data(contentsOf: url))
  }

  func validate() throws {
    guard schemaVersion == 1 else {
      throw CatalogError.unsupportedSchema(schemaVersion)
    }
    guard identityVersion == Int(IdentityFaceVersion.v1.rawValue) else {
      throw CatalogError.unsupportedIdentityVersion(identityVersion)
    }
    guard eyeDiameterRatio.isFinite, (0.08...0.25).contains(eyeDiameterRatio) else {
      throw CatalogError.invalidValue("eyeDiameterRatio")
    }
    guard !emotions.isEmpty else {
      throw CatalogError.invalidValue("emotions")
    }

    var emotionIDs = Set<String>()
    for emotion in emotions {
      try validateID(emotion.id, insertedInto: &emotionIDs)
      guard emotion.weight.isFinite, emotion.weight > 0 else {
        throw CatalogError.invalidValue("emotion.\(emotion.id).weight")
      }
      guard !emotion.gestures.isEmpty else {
        throw CatalogError.invalidValue("emotion.\(emotion.id).gestures")
      }

      var gestureIDs = Set<String>()
      for gesture in emotion.gestures {
        try validateID(gesture.id, insertedInto: &gestureIDs)
        guard gesture.weight.isFinite, gesture.weight > 0 else {
          throw CatalogError.invalidValue("gesture.\(gesture.id).weight")
        }
        guard !gesture.steps.isEmpty else {
          throw CatalogError.invalidValue("gesture.\(gesture.id).steps")
        }

        for (index, step) in gesture.steps.enumerated() {
          let field = "gesture.\(gesture.id).steps[\(index)]"
          guard step.x.isFinite, step.y.isFinite,
            abs(step.x) <= 1.5, abs(step.y) <= 1.5
          else {
            throw CatalogError.invalidValue("\(field).offset")
          }
          guard step.durationScale.isFinite,
            (0.15...4).contains(step.durationScale)
          else {
            throw CatalogError.invalidValue("\(field).durationScale")
          }
          guard step.holdScale.isFinite, (0...6).contains(step.holdScale) else {
            throw CatalogError.invalidValue("\(field).holdScale")
          }
          guard step.curve.x1.isFinite, step.curve.y1.isFinite,
            step.curve.x2.isFinite, step.curve.y2.isFinite,
            (0...1).contains(step.curve.x1),
            (0...1).contains(step.curve.x2),
            (-1...2).contains(step.curve.y1),
            (-1...2).contains(step.curve.y2)
          else {
            throw CatalogError.invalidValue("\(field).curve")
          }
        }
      }
    }
  }

  private init(
    schemaVersion: Int,
    identityVersion: Int,
    eyeDiameterRatio: Double,
    emotions: [Emotion]
  ) {
    self.schemaVersion = schemaVersion
    self.identityVersion = identityVersion
    self.eyeDiameterRatio = eyeDiameterRatio
    self.emotions = emotions
  }

  private func weightedElement<Element>(
    in elements: [Element],
    selector: UInt16,
    weight: KeyPath<Element, Double>
  ) -> Element {
    let totalWeight = elements.reduce(0) { $0 + $1[keyPath: weight] }
    let target = Double(selector) / 65_536 * totalWeight
    var cumulative = 0.0

    for element in elements {
      cumulative += element[keyPath: weight]
      if target < cumulative {
        return element
      }
    }

    return elements[elements.index(before: elements.endIndex)]
  }

  private func validateID(_ id: String, insertedInto ids: inout Set<String>) throws {
    guard !id.isEmpty, id == id.lowercased(),
      id.allSatisfy({ $0.isLowercase || $0.isNumber || $0 == "-" })
    else {
      throw CatalogError.invalidValue("id.\(id)")
    }
    guard ids.insert(id).inserted else {
      throw CatalogError.duplicateID(id)
    }
  }

  private static let fallbackV1 = IdentityFaceMotionCatalog(
    schemaVersion: 1,
    identityVersion: 1,
    eyeDiameterRatio: 0.145,
    emotions: [
      Emotion(
        id: "observant",
        category: .lateral,
        weight: 1,
        gestures: [
          Gesture(
            id: "side-and-back",
            weight: 1,
            steps: [
              Step(
                x: 1.2,
                y: 0.04,
                durationScale: 1,
                holdScale: 1.15,
                curve: Curve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
              ),
              Step(
                x: 0,
                y: 0,
                durationScale: 0.9,
                holdScale: 1,
                curve: Curve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
              ),
            ]
          )
        ]
      )
    ]
  )
}

private final class IdentityFaceResourceToken: NSObject {}
