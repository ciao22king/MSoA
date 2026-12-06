import AppKit

/// Minimal demokit used only by the snapshot demo. It keeps the demo app's
/// tree in a real NSView host so the layout can be exercised the same way
/// as the headless snapshot.
public final class DemoApp {
  public let host = NSView()
  public init() {}
}
