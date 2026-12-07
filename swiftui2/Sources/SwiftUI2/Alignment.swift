import AppKit

/// Public alignment marker types mirroring SwiftUI.VerticalAlignment
/// and SwiftUI.HorizontalAlignment, with the concrete `.center` member
/// that our stacks and demo code use.
public protocol VerticalAlignment {
  var alignmentGuide: CGFloat { get }
}

extension VerticalAlignment {
  public static var center: VerticalAlignment { Center() }
}

public struct Center: VerticalAlignment {
  public var alignmentGuide: CGFloat { 0 }
}

public protocol HorizontalAlignment {
  var alignmentGuide: CGFloat { get }
}

extension HorizontalAlignment {
  public static var center: HorizontalAlignment { HCenter() }
}

public struct HCenter: HorizontalAlignment {
  public var alignmentGuide: CGFloat { 0 }
}
