import SwiftUI

enum FindraPalette {
    static func windowBackground(_ scheme: ColorScheme) -> Color { Color(nsColor: .windowBackgroundColor) }
    static func surface(_ scheme: ColorScheme) -> Color { Color(nsColor: .textBackgroundColor) }
    static func toolbar(_ scheme: ColorScheme) -> Color { Color(nsColor: .windowBackgroundColor) }
    static func statusBar(_ scheme: ColorScheme) -> Color { Color(nsColor: .windowBackgroundColor) }
    static func separator(_ scheme: ColorScheme) -> Color { Color(nsColor: .separatorColor) }
}
