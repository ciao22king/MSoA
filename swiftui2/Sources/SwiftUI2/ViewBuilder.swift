import AppKit

/// A SwiftUI-style result builder for VStack/HStack content.
@resultBuilder
struct ViewBuilder {
  static func buildBlock(_ views: [View]...) -> [View] {
    views.flatMap { $0 }
  }
  static func buildEither(first: [View]) -> [View] { first }
  static func buildEither(second: [View]) -> [View] { second }
}

extension View {
  typealias Body = [View]

  /// Produces the body closure that VStack/HStack take. The builder
  /// resolves essentially a result of child views.
  func body() -> [View] {
    return [self]
  }
}
