import SwiftUI

/// Свет на кромке стекла. Модель света взята из Glisse (github.com/0kzh/glisse, MIT, © Kelvin Zhang),
/// где она измерена по настоящему Liquid Glass: тонкая линия, ярче всего у самого края, и слабое свечение внутрь.
/// Свет слева сверху освещает верх и левую сторону, отражение — низ и правую, а в двух других углах линия слабеет.
/// Рисуется той же фигурой, что и плитка, поэтому всегда точно совпадает с её краем.
struct Rim<S: InsettableShape>: View {
    let shape: S

    @Environment(\.glassLook) private var look

    private static var light: LinearGradient {
        LinearGradient(stops: [.init(color: .white, location: 0), .init(color: .white.opacity(0.85), location: 0.36),
                               .init(color: .white.opacity(0.4), location: 0.5),
                               .init(color: .white.opacity(0.85), location: 0.64), .init(color: .white, location: 1)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        ZStack {
            shape.strokeBorder(Self.light, lineWidth: 2.5).opacity(0.03)
            shape.strokeBorder(Self.light, lineWidth: 0.5).opacity(look == .clear(dense: true) ? 0.46 : 0.36)
        }
    }
}
