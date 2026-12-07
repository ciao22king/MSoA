import CoreGraphics

/// A control that runs an action when pressed, with SwiftUI's initialisers.
/// This module has no window server, so the action runs only if a host calls
/// it; the snapshot draws the label.
public struct Button<Label: View>: View {
  public let action: () -> Void
  let label: Label

  public init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
    self.action = action
    self.label = label()
  }

  public var body: Never {
    fatalError("Button draws its label itself")
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    return label._size(fitting: proposal)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    label._paint(into: ctx, in: rect)
  }

  /// Runs the action, for a host that has input.
  public func perform() {
    action()
  }
}

public extension Button where Label == Text {
  init(_ title: String, action: @escaping () -> Void) {
    self.init(action: action, label: { Text(title) })
  }
}
