import CoreGraphics

/// A view that builds one child per element of a collection, with the
/// initialisers SwiftUI offers.
///
/// Real SwiftUI's collection initialiser asks for `Identifiable`, which macOS
/// only has from 10.15; here an element is its own identity, so it only has to
/// be Hashable. Ranges keep working exactly as they do in SwiftUI.
public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content: View>: View {
  let data: Data
  let content: (Data.Element) -> Content

  public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) where Data.Element: Hashable, Data.Element == ID {
    self.data = data
    self.content = content
  }

  public init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Content) where Data == Range<Int>, ID == Int {
    self.data = data
    self.content = content
  }

  public var body: Never {
    fatalError("ForEach builds its rows itself")
  }

  var items: [AnyView] {
    var built: [AnyView] = []
    for element in data {
      built.append(AnyView(content(element)))
    }
    return built
  }

  public func _size(fitting proposal: CGSize) -> CGSize {
    var height: CGFloat = 0
    var width: CGFloat = 0
    for child in items {
      let size = child._size(fitting: CGSize(width: proposal.width, height: CGFloat.greatestFiniteMagnitude))
      width = max(width, size.width)
      height += size.height
    }
    return CGSize(width: width, height: height)
  }

  public func _paint(into ctx: CGContext, in rect: CGRect) {
    var cursor = rect.maxY
    for child in items {
      let size = child._size(fitting: rect.size)
      let frame = CGRect(x: rect.minX, y: cursor - size.height, width: size.width, height: size.height)
      child._paint(into: ctx, in: frame)
      cursor -= size.height
    }
  }
}

extension ForEach: ChildListProvider {
  var childList: [AnyView] {
    return items
  }
}
