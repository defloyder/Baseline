import AppKit

/// Появление каплей: панель вытекает из значка в строке меню, вытягивается вниз чуть дальше, чем нужно, и пружинит на место.
/// Ширина и высота пружинят по-разному, поэтому стекло выглядит жидким. Движется готовый слой целиком,
/// его считает видеокарта: содержимое не перерисовывается, а после открытия ничего не анимируется.
enum Drip {
    /// Отладка: `-slow 10` замедляет движение в десять раз, чтобы рассмотреть его по кадрам.
    static let slow = max(1, UserDefaults.standard.double(forKey: "slow"))
    private static let openTime = 0.80, closeTime = 0.17

    static func open(_ p: NSPanel, from x: CGFloat) {
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        fade(p, to: 1, time: calm ? 0.14 : 0.16)
        guard !calm else { return }
        run(p, x, openTime) { t in
            (0.42 + 0.58 * spring(t, speed: 15, damping: 0.74), 0.16 + 0.84 * spring(t, speed: 13, damping: 0.70))
        }
    }

    /// Капля втягивается обратно в значок.
    static func close(_ p: NSPanel, to x: CGFloat, done: @escaping () -> Void) {
        fade(p, to: 0, time: closeTime, done: done)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        run(p, x, closeTime) { t in let k = pow(t / closeTime, 2); return (1 - 0.30 * k, 1 - 0.42 * k) }
    }

    private static func fade(_ p: NSPanel, to alpha: CGFloat, time: Double, done: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ $0.duration = time * slow; p.animator().alphaValue = alpha }, completionHandler: done)
    }

    /// Затухающая пружина: от 0 к 1 с небольшим перелётом.
    private static func spring(_ t: Double, speed w: Double, damping z: Double) -> Double {
        let d = w * (1 - z * z).squareRoot()
        return 1 - exp(-z * w * t) * (cos(d * t) + z * w / d * sin(d * t))
    }

    /// Масштаб слоя относительно точки под значком; `x` в координатах окна.
    private static func run(_ p: NSPanel, _ x: CGFloat, _ time: Double, scale: (Double) -> (x: Double, y: Double)) {
        guard let view = p.contentView, let layer = view.layer else { return }
        let size = view.bounds.size, a = layer.anchorPoint
        let cx = x - a.x * size.width, cy = size.height - a.y * size.height
        let steps = Int(time * 120)
        let move = CAKeyframeAnimation(keyPath: "transform")
        move.values = (0...steps).map { i in
            var s = scale(time * Double(i) / Double(steps))
            if i == steps, abs(s.y - 1) < 0.02 { s = (1, 1) }
            var m = CATransform3DMakeTranslation(cx * (1 - s.x), cy * (1 - s.y), 0)
            m = CATransform3DScale(m, s.x, s.y, 1)
            return NSValue(caTransform3D: m)
        }
        move.duration = time * slow
        move.fillMode = .forwards
        move.isRemovedOnCompletion = time == openTime  // при закрытии слой остаётся сжатым, пока окно не исчезнет
        layer.add(move, forKey: "drip")
    }
}
