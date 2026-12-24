import AppKit
import SwiftUI

/// Лёгкое размытие под плитками, которое растекается вокруг панели и плавно сходит на нет, как в Пункте управления.
/// Публичного API для такого размытия нет; если системный слой пропадёт, останется просто прозрачное стекло.
struct Backdrop: NSViewRepresentable {
    let radius: Double
    func makeNSView(context: Context) -> BackdropView { BackdropView(radius: radius) }
    func updateNSView(_ view: BackdropView, context: Context) {}
}

final class BackdropView: NSView {
    private let blur = (NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init()
    private var drawnSize = CGSize.zero

    private let radius: Double

    init(radius: Double) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        if let blur {
            blur.setValue(true, forKey: "windowServerAware")
            blur.setValue(1.0, forKey: "scale")
            layer?.addSublayer(blur)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Размытие проступает, пока панель раскрывается, а не едет вместе с ней по узору обоев.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let blur else { return }
        let appear = CAKeyframeAnimation(keyPath: "opacity")
        appear.values = [0, 0, 1]; appear.keyTimes = [0, 0.25, 1]
        appear.timingFunctions = [.init(name: .linear), .init(name: .easeInEaseOut)]
        appear.duration = 0.45 * Drip.slow
        blur.add(appear, forKey: "appear")
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0, bounds.size != drawnSize, let mask = Self.mask(bounds.size) else { return }
        drawnSize = bounds.size
        CATransaction.begin(); CATransaction.setDisableActions(true)
        blur?.frame = bounds
        let make = NSSelectorFromString("filterWithType:")
        if let blur, let type = NSClassFromString("CAFilter") as? NSObject.Type, type.responds(to: make),
           let filter = type.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject {
            filter.setValue(radius, forKey: "inputRadius")
            filter.setValue(mask, forKey: "inputMaskImage")
            filter.setValue(true, forKey: "inputNormalizeEdges")
            blur.filters = [filter]
        }
        CATransaction.commit()
    }

    /// Маска силы размытия: полная под плитками, снаружи плавно спадает до нуля.
    private static func mask(_ size: CGSize) -> CGImage? {
        let w = Int(size.width / 2), h = Int(size.height / 2)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let m = PanelView.margin, tiles = CGRect(x: m, y: PanelView.topMargin, width: size.width - 2 * m, height: size.height - m - PanelView.topMargin)
        let radius = 22.0, inside = 8.0, outside = 50.0
        let hx = tiles.width / 2 - radius, hy = tiles.height / 2 - radius
        for y in 0..<h {
            for x in 0..<w {
                // расстояние до скруглённого прямоугольника: меньше нуля внутри
                let qx = abs(Double(x) * 2 + 1 - tiles.midX) - hx, qy = abs(Double(y) * 2 + 1 - tiles.midY) - hy
                let d = hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - radius
                let t = min(1, max(0, (outside - d) / (inside + outside)))
                // Сверху окно кончается у строки меню: в углах размытие гаснет заранее, чтобы не было видно обрезанного края.
                let edge = min(1, max(0, (Double(y) * 2 + 1) / 44)), soft = edge * edge * (3 - 2 * edge)
                let beside = min(1, max(0, d / 6))
                px[(y * w + x) * 4 + 3] = UInt8(255 * pow(t, 2.4) * (1 - beside * (1 - soft)))
            }
        }
        guard let data = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}
