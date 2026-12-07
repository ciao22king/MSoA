import AppKit

/// The font surface we expose from the SwiftUI module, mirroring the real
/// SwiftUI.Font.initializer surface we need for the demo target. This is
/// intentionally small: we provide the system font with size and optional
/// weight and map it to an NSFont. The real SwiftUI.Font is much richer;
/// we only ship what the acceptance snapshot needs so the source code
/// compiles as written.
public struct Font {
  let nsFont: NSFont

  public static func system(size: CGFloat, weight: SwiftUI.Font.Weight = .regular) -> Font {
    let uiFont = NSFont.systemFont(ofSize: size, weight: weight.nsWeight)
    return Font(nsFont: uiFont)
  }

  /// Convenience used by the renderer and by modifier code.
  fileprivate init(nsFont: NSFont) {
    self.nsFont = nsFont
  }
}

extension Font {
  public enum Weight {
    case ultraLight
    case thin
    case light
    case regular
    case medium
    case semibold
    case bold
    case heavy
    case black
  }
}

extension Font.Weight {
  fileprivate var nsWeight: NSFont.Weight {
    switch self {
    case .ultraLight: return .ultraLight
    case .thin: return .thin
    case .light: return .light
    case .regular: return .regular
    case .medium: return .medium
    case .semibold: return .semibold
    case .bold: return .bold
    case .heavy: return .heavy
    case .black: return .black
    }
  }
}
