import AppKit

/// A see-through backdrop. On macOS 26 and later it is real Liquid Glass (`NSGlassEffectView`);
/// before that, the lightest `NSVisualEffectView` blur. The glass class is looked up by name and
/// driven through KVC because the Command Line Tools SDK this app is built with predates it;
/// only its public properties (`style`, `cornerRadius`, `tintColor`) are used.
final class GlassBackdrop: NSView {
    /// `clear` barely blurs, so text behind stays readable; `regular` frosts more.
    enum Look: Int { case regular = 0, clear = 1 }

    static let glassClass: NSView.Type? = NSClassFromString("NSGlassEffectView") as? NSView.Type
    static var isLiquid: Bool { glassClass != nil }

    private let glass: NSView?
    private let effect: NSVisualEffectView?
    private var shapeKey = ""

    init(look: Look, tint: NSColor? = nil) {
        if let cls = Self.glassClass {
            let g = cls.init(frame: .zero)
            if g.responds(to: NSSelectorFromString("setStyle:")) { g.setValue(look.rawValue, forKey: "style") }
            glass = g
            effect = nil
        } else {
            let e = NSVisualEffectView()
            e.material = look == .clear ? .fullScreenUI : .hudWindow
            e.blendingMode = .behindWindow
            e.state = .active               // keep blurring: this app is never the active one
            glass = nil
            effect = e
        }
        super.init(frame: .zero)
        if let v = glass ?? effect { addSubview(v) }
        self.tint = tint
        applyTint()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // purely decorative

    /// A faint colour wash inside the glass (ignored by the pre-26 fallback).
    var tint: NSColor? { didSet { if tint != oldValue { applyTint() } } }
    private func applyTint() {
        guard let g = glass, g.responds(to: NSSelectorFromString("setTintColor:")) else { return }
        g.setValue(tint, forKey: "tintColor")
    }

    /// Rounded shape filling this view's bounds. `flush` names the screen edge the shape touches:
    /// those two corners are square (the compact rail hugging the edge).
    func setShape(radius: CGFloat, flush: Edge?) {
        let b = bounds
        let key = "\(b.size) \(radius) \(flush?.rawValue ?? "-")"
        guard key != shapeKey else { return }
        shapeKey = key
        if let g = glass {
            // The glass only has one radius, so push the flush side out of view by a radius:
            // this view clips it, which leaves square corners on that side.
            var f = b
            switch flush {
            case .left?: f.origin.x -= radius; f.size.width += radius
            case .right?: f.size.width += radius
            case .bottom?: f.origin.y -= radius; f.size.height += radius
            case .top?: f.size.height += radius
            case nil: break
            }
            if flush != nil { wantsLayer = true }
            layer?.masksToBounds = flush != nil
            g.frame = f
            if g.responds(to: NSSelectorFromString("setCornerRadius:")) { g.setValue(radius, forKey: "cornerRadius") }
        } else if let e = effect {
            e.frame = b
            let path = Self.path(b, radius: radius, flush: flush)
            e.maskImage = NSImage(size: b.size, flipped: false) { _ in
                guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
                ctx.addPath(path); ctx.setFillColor(.black); ctx.fillPath()
                return true
            }
        }
    }

    /// Rounded rect whose corners on the `flush` edge are square.
    static func path(_ r: CGRect, radius: CGFloat, flush: Edge?) -> CGPath {
        let p = CGMutablePath()
        let (minX, minY, maxX, maxY) = (r.minX, r.minY, r.maxX, r.maxY)
        // corners: bl, br, tr, tl
        func rad(_ corner: Int) -> CGFloat {
            guard let e = flush else { return radius }
            switch (e, corner) {
            case (.left, 0), (.left, 3), (.right, 1), (.right, 2), (.top, 2), (.top, 3), (.bottom, 0), (.bottom, 1): return 0
            default: return radius
            }
        }
        p.move(to: CGPoint(x: minX + rad(0), y: minY))
        p.addLine(to: CGPoint(x: maxX - rad(1), y: minY))
        p.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + rad(1)), radius: rad(1))
        p.addLine(to: CGPoint(x: maxX, y: maxY - rad(2)))
        p.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - rad(2), y: maxY), radius: rad(2))
        p.addLine(to: CGPoint(x: minX + rad(3), y: maxY))
        p.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - rad(3)), radius: rad(3))
        p.addLine(to: CGPoint(x: minX, y: minY + rad(0)))
        p.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + rad(0), y: minY), radius: rad(0))
        p.closeSubpath()
        return p
    }
}
