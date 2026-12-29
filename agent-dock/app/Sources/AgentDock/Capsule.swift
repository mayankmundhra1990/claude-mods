import AppKit
import QuartzCore
import DockCore

/// Colours and metrics lifted from mockup/index.html.
enum Palette {
    static func rgba(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }
    static let red = rgba(255, 90, 95)
    static let amber = rgba(245, 177, 61)
    static let blue = rgba(76, 141, 255)
    static let green = rgba(52, 199, 123)
    static let grey = rgba(138, 143, 152)
    static let yellow = rgba(231, 211, 90)
    static let clearDim = rgba(16, 18, 24, 0.22)      // see-through body: a hint of smoke, no blur
    static let frostDim = rgba(20, 22, 28, 0.30)      // over the frosted sheet
    static let idleOpacity: CGFloat = 0.62
    static let glassLine = rgba(255, 255, 255, 0.09)
    static let capFill = rgba(255, 255, 255, 0.06)
    static let capLine = rgba(255, 255, 255, 0.07)
    static let nameText = NSColor(srgbRed: 242 / 255, green: 243 / 255, blue: 245 / 255, alpha: 1)
    static let subText = NSColor(srgbRed: 169 / 255, green: 174 / 255, blue: 184 / 255, alpha: 1)
    static let badgeFill = rgba(255, 90, 95, 0.22)
    static let badgeText = NSColor(srgbRed: 1, green: 179 / 255, blue: 181 / 255, alpha: 1)
}

enum CapsuleStyle: Equatable {
    case full        // name + sub-status (vertical dock)
    case nameOnly    // name (horizontal row)
    case dot         // compact rail
}

/// What a capsule shows. Equatable so the controller only touches layers when something changed.
struct CapsuleModel: Equatable {
    var id: String
    var name: String
    var sub: String
    var state: DockState
    var badge: Int
    var color: AgentColor? = nil
}

/// One capsule, drawn entirely with CALayers. Every animation is a repeating Core Animation
/// animation, committed once per state change and then run by the render server, so the
/// app itself does no per-frame work.
final class CapsuleLayer: CALayer {
    static let orbSize: CGFloat = 22
    static let nameFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let subFont = NSFont.systemFont(ofSize: 11, weight: .regular)
    static let badgeFont = NSFont.systemFont(ofSize: 10.5, weight: .bold)

    private(set) var model: CapsuleModel?
    private(set) var capStyle: CapsuleStyle = .full
    private var animWidth: CGFloat = -1
    /// See-through look: the capsule is drawn as coloured glass in the agent's colour (translucent
    /// fill that is darker in the middle, bright rim, top highlight, faint inner shadow). No blur,
    /// so text behind it stays readable. false = the plain fill used over the frosted sheet.
    var glassy = false { didSet { if glassy != oldValue { animWidth = -1 } } }   // forces a restyle
    private let tintL = CAGradientLayer()      // the coloured glass itself
    private let sheen = CAGradientLayer()      // specular highlight along the top edge
    private let inner = CAShapeLayer()         // inner shadow hugging the edge
    private let rim = CAGradientLayer()        // thin bright rim
    private let rimMask = CAShapeLayer()
    private let scrim = CALayer()              // soft dark cloud behind the label block (shadow only, no fill)
    private let nameGlow = CATextLayer()       // dark copies under the labels: a thin glow that keeps
    private let subGlow = CATextLayer()        // them legible over light or dark text behind

    let body = CALayer()          // the visible pill; nudges and dims
    private let sweep = CAGradientLayer()
    private let orb = CALayer()
    private let dot = CALayer()
    private let halo = CALayer()
    private let ring = CAGradientLayer()
    private let disc = CALayer()           // dark inner disc behind the turning ring
    private let ringMask = CAShapeLayer()
    private let tick = CATextLayer()
    private let alert = CALayer()             // stuck: small amber "!" on the orb, the only non-agent colour
    private let alertT = CATextLayer()
    private let nameL = CATextLayer()
    private let subL = CATextLayer()
    private let badgeL = CALayer()
    private let badgeT = CATextLayer()

    override init() {
        super.init()
        addSublayer(body)
        body.masksToBounds = true
        body.borderWidth = 1
        for l in [tintL, inner, sheen, rim] as [CALayer] { body.addSublayer(l) }
        body.addSublayer(sweep)
        body.addSublayer(orb)
        orb.addSublayer(halo)
        orb.addSublayer(disc)
        orb.addSublayer(ring)
        orb.addSublayer(dot)
        orb.addSublayer(tick)
        orb.addSublayer(alert)
        alert.addSublayer(alertT)
        alert.backgroundColor = Palette.amber
        alertT.string = "!"
        alertT.alignmentMode = .center
        alertT.font = NSFont.systemFont(ofSize: 9, weight: .black)
        alertT.fontSize = 9
        alertT.foregroundColor = Palette.rgba(30, 20, 5)
        body.addSublayer(scrim)
        body.addSublayer(nameGlow)
        body.addSublayer(subGlow)
        body.addSublayer(nameL)
        body.addSublayer(subL)
        body.addSublayer(badgeL)
        badgeL.addSublayer(badgeT)

        sweep.startPoint = CGPoint(x: 0, y: 0.45); sweep.endPoint = CGPoint(x: 1, y: 0.55)
        sweep.colors = [CGColor.clear, Palette.rgba(76, 141, 255, 0.16), CGColor.clear]
        sweep.locations = [0.3, 0.5, 0.7]

        ring.type = .conic
        ring.startPoint = CGPoint(x: 0.5, y: 0.5); ring.endPoint = CGPoint(x: 0.5, y: 0)
        ring.colors = [CGColor.clear, CGColor.clear, Palette.blue, CGColor.clear]
        ring.locations = [0, 0.35, 0.7, 1]
        ringMask.fillColor = nil
        ringMask.strokeColor = CGColor.white
        ringMask.lineWidth = 2
        ring.mask = ringMask

        tick.string = "✓"
        tick.alignmentMode = .center
        tick.font = NSFont.systemFont(ofSize: 11, weight: .heavy)
        tick.fontSize = 11
        tick.foregroundColor = Palette.rgba(11, 26, 16)

        for t in [nameL, subL, badgeT] { t.truncationMode = .end; t.isWrapped = false }
        nameL.font = Self.nameFont; nameL.fontSize = 13; nameL.foregroundColor = Palette.nameText.cgColor
        subL.font = Self.subFont; subL.fontSize = 11; subL.foregroundColor = Palette.subText.cgColor
        badgeT.font = Self.badgeFont; badgeT.fontSize = 10.5; badgeT.foregroundColor = Palette.badgeText.cgColor
        badgeT.alignmentMode = .center
        badgeL.backgroundColor = Palette.badgeFill
        // Labels: a soft dark shadow, plus (when glassy) a dark copy underneath with its own tight
        // shadow, which together read as a thin dark glow. Rasterised, so the render server blurs
        // each once, not on every frame of a neighbour's animation.
        for t in [nameL, subL, nameGlow, subGlow, badgeT] {
            t.shadowColor = CGColor(gray: 0, alpha: 1); t.shadowOpacity = 0.85
            t.shadowRadius = 2; t.shadowOffset = CGSize(width: 0, height: -0.5)
            t.shouldRasterize = true
        }
        for t in [nameGlow, subGlow] {
            t.truncationMode = .end; t.isWrapped = false
            t.foregroundColor = CGColor(gray: 0, alpha: 0.8)
            t.shadowRadius = 1.5; t.shadowOpacity = 1; t.shadowOffset = .zero
        }
        nameGlow.font = Self.nameFont; nameGlow.fontSize = 13
        subGlow.font = Self.subFont; subGlow.fontSize = 11

        scrim.shadowColor = CGColor(gray: 0, alpha: 1)
        scrim.shadowOpacity = 0.5; scrim.shadowRadius = 5; scrim.shadowOffset = .zero

        // drawn glass
        tintL.startPoint = CGPoint(x: 0.5, y: 1); tintL.endPoint = CGPoint(x: 0.5, y: 0)
        tintL.locations = [0, 0.5, 1]
        sheen.startPoint = CGPoint(x: 0.5, y: 1); sheen.endPoint = CGPoint(x: 0.5, y: 0)
        sheen.colors = [CGColor(gray: 1, alpha: 0.26), CGColor(gray: 1, alpha: 0.05), CGColor(gray: 1, alpha: 0)]
        sheen.locations = [0, 0.32, 0.55]
        inner.fillRule = .evenOdd
        inner.fillColor = CGColor(gray: 0, alpha: 1)
        inner.shadowColor = CGColor(gray: 0, alpha: 1)
        inner.shadowOpacity = 0.45; inner.shadowRadius = 3; inner.shadowOffset = CGSize(width: 0, height: 1)
        rim.startPoint = CGPoint(x: 0, y: 1); rim.endPoint = CGPoint(x: 1, y: 0)
        rim.locations = [0, 0.5, 1]
        rimMask.fillColor = nil; rimMask.strokeColor = CGColor.white; rimMask.lineWidth = 1
        rim.mask = rimMask

        // no implicit animations on layout changes
        let none: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(),
                                        "contents": NSNull(), "opacity": NSNull(), "hidden": NSNull(),
                                        "backgroundColor": NSNull(), "borderColor": NSNull(), "path": NSNull(),
                                        "string": NSNull(), "foregroundColor": NSNull(), "transform": NSNull(),
                                        "shadowPath": NSNull(), "colors": NSNull()]
        for l in [self, body, sweep, orb, dot, halo, disc, ring, alert, alertT, ringMask, tick, nameL, subL, badgeL, badgeT,
                  tintL, sheen, inner, rim, rimMask, nameGlow, subGlow, scrim] as [CALayer] {
            l.actions = none
        }
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func setScale(_ s: CGFloat) {
        for l in [nameL, subL, badgeT, tick, alertT, nameGlow, subGlow] { l.contentsScale = s }
        for l in [nameL, subL, badgeT, nameGlow, subGlow] { l.rasterizationScale = s }
        contentsScale = s
    }

    static func textWidth(_ s: String, _ f: NSFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: f]).width)
    }

    /// Natural size of a capsule for this model and style (before the dock stretches widths).
    static func naturalSize(_ m: CapsuleModel, _ style: CapsuleStyle) -> CGSize {
        switch style {
        case .dot: return CGSize(width: 30, height: 30)
        case .nameOnly:
            var w = 6 + orbSize + 8 + textWidth(m.name, nameFont) + 12
            if m.badge > 0 { w += 8 + textWidth("\(m.badge)", badgeFont) + 14 }
            return CGSize(width: w, height: 38)
        case .full:
            var w = 9 + orbSize + 9 + max(textWidth(m.name, nameFont), min(textWidth(m.sub, subFont), 210)) + 12
            if m.badge > 0 { w += 8 + textWidth("\(m.badge)", badgeFont) + 14 }
            return CGSize(width: max(168, min(w, 300)), height: 46)
        }
    }

    func configure(_ m: CapsuleModel, style: CapsuleStyle) {
        // the sweep's travel depends on the width, so a resize restarts the animations too
        let stateChanged = model?.state != m.state || model?.color != m.color || self.capStyle != style || model == nil
            || abs(bounds.width - animWidth) > 0.5
        // a real change of state (not a resize or a first draw) cross-fades the orb instead of snapping
        if let old = model, old.state != m.state, capStyle == style {
            let t = CATransition(); t.type = .fade; t.duration = 0.25
            orb.add(t, forKey: "state")
        }
        model = m
        self.capStyle = style
        nameL.string = m.name; nameGlow.string = m.name
        subL.string = m.sub; subGlow.string = m.sub
        badgeT.string = "\(m.badge)"
        if stateChanged { applyState() }
        layoutContents()
        if stateChanged { startAnimations() }
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        layoutContents()
    }

    private func layoutContents() {
        guard let m = model else { return }
        body.frame = bounds
        let h = bounds.height
        let dotStyle = capStyle == .dot
        body.cornerRadius = h / 2
        body.backgroundColor = glassy || dotStyle ? CGColor.clear : Palette.capFill
        for l in [tintL, sheen, rim, inner] as [CALayer] { l.frame = body.bounds }
        let edge = CGPath(roundedRect: body.bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: h / 2 - 0.5, cornerHeight: h / 2 - 0.5, transform: nil)
        rimMask.frame = body.bounds
        rimMask.path = edge
        // a frame around the capsule, just outside it: only its shadow falls inside, along the edge
        let around = CGMutablePath()
        around.addRect(body.bounds.insetBy(dx: -12, dy: -12))
        around.addPath(CGPath(roundedRect: body.bounds, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
        inner.path = around
        let o = Self.orbSize
        let left: CGFloat = dotStyle ? (bounds.width - o) / 2 : (capStyle == .full ? 9 : 6)
        orb.frame = CGRect(x: left, y: (h - o) / 2, width: o, height: o)
        let ob = orb.bounds
        halo.frame = ob; halo.cornerRadius = o / 2
        ring.frame = ob
        disc.frame = ob.insetBy(dx: 2, dy: 2); disc.cornerRadius = disc.frame.width / 2
        disc.backgroundColor = Palette.rgba(35, 38, 45, glassy ? 0.6 : 1)
        ringMask.frame = ob
        ringMask.path = CGPath(ellipseIn: ob.insetBy(dx: 1, dy: 1), transform: nil)
        let inset: CGFloat = m.state == .waiting ? 8 : (m.state == .justFinished ? 4 : 6)
        dot.frame = ob.insetBy(dx: inset, dy: inset); dot.cornerRadius = dot.frame.width / 2
        tick.frame = CGRect(x: 0, y: (o - 14) / 2 - 0.5, width: o, height: 14)
        alert.frame = CGRect(x: o - 10, y: o - 10, width: 11, height: 11); alert.cornerRadius = 5.5
        alertT.frame = CGRect(x: 0, y: 0, width: 11, height: 11)
        sweep.frame = body.bounds

        nameL.isHidden = dotStyle
        subL.isHidden = capStyle != .full
        nameGlow.isHidden = dotStyle || !glassy
        subGlow.isHidden = capStyle != .full || !glassy
        badgeL.isHidden = dotStyle || m.badge == 0
        let textX = orb.frame.maxX + (capStyle == .full ? 9 : 8)
        var right = bounds.width - 12
        if !badgeL.isHidden {
            let bw = Self.textWidth(badgeT.string as? String ?? "", Self.badgeFont) + 14
            let bh: CGFloat = 16
            badgeL.frame = CGRect(x: right - bw, y: (h - bh) / 2, width: bw, height: bh)
            badgeL.cornerRadius = bh / 2
            badgeT.frame = CGRect(x: 0, y: 1.5, width: bw, height: 13)
            right = badgeL.frame.minX - 8
        }
        let tw = max(0, right - textX)
        if capStyle == .full {
            // name line (13pt, ~16 high) above sub line (11pt, ~13 high), centred as a block
            let block: CGFloat = 16 + 13
            let top = (h + block) / 2
            nameL.frame = CGRect(x: textX, y: top - 16, width: tw, height: 16)
            subL.frame = CGRect(x: textX, y: top - 16 - 14, width: tw, height: 14)
        } else {
            nameL.frame = CGRect(x: textX, y: (h - 16) / 2, width: tw, height: 16)
        }
        nameGlow.frame = nameL.frame
        subGlow.frame = subL.frame
        // the cloud covers just the words, not the whole capsule
        scrim.isHidden = dotStyle || !glassy
        if !scrim.isHidden {
            var words = min(tw, Self.textWidth(m.name, Self.nameFont))
            var block = nameL.frame
            if capStyle == .full {
                words = max(words, min(tw, Self.textWidth(m.sub, Self.subFont)))
                block = block.union(subL.frame)
            }
            block.size.width = words
            scrim.frame = body.bounds
            scrim.shadowPath = CGPath(roundedRect: block.insetBy(dx: -3, dy: 0), cornerWidth: 7, cornerHeight: 7, transform: nil)
        }
    }

    /// Colour = which agent (its chat colour); state is shown only by motion and glyphs.
    private func applyState() {
        guard let m = model else { return }
        let dotStyle = capStyle == .dot
        let c = Palette.agent(m.color)
        halo.isHidden = m.state != .needsYou
        ring.isHidden = m.state != .working
        disc.isHidden = m.state != .working
        tick.isHidden = m.state != .justFinished
        alert.isHidden = m.state != .stuck
        sweep.isHidden = m.state != .working || dotStyle
        body.opacity = m.state == .idle ? Float(Palette.idleOpacity) : 1
        halo.backgroundColor = c
        halo.opacity = 0.35
        dot.backgroundColor = c
        dot.opacity = m.state == .idle ? 0.55 : (glassy ? 0.9 : 1)
        alert.opacity = glassy ? 0.9 : 1
        // coloured glass: the agent's colour, darker through the middle so labels have something to sit on
        for l in [tintL, sheen, rim, inner] as [CALayer] { l.isHidden = !glassy }
        tintL.colors = [Palette.agentShade(m.color, 0.62, 0.34), Palette.agentShade(m.color, 0.30, 0.42),
                        Palette.agentShade(m.color, 0.50, 0.36)]
        rim.colors = [CGColor(gray: 1, alpha: 0.65), Palette.agentRGB(m.color, 0.35), CGColor(gray: 1, alpha: 0.30)]
        ring.colors = [CGColor.clear, CGColor.clear, c, CGColor.clear]
        sweep.colors = [CGColor.clear, Palette.agentRGB(m.color, 0.16), CGColor.clear]
        badgeL.backgroundColor = Palette.neutralBadgeFill
        badgeT.foregroundColor = CGColor(gray: 0.96, alpha: 1)
        body.borderColor = glassy ? Palette.agentRGB(m.color, m.color == nil ? 0.25 : 0.50)
            : (dotStyle ? CGColor.clear : Palette.agentRGB(m.color, m.color == nil ? 0.10 : 0.38))
    }

    private func startAnimations() {
        for l in [body, sweep, ring, halo, dot] as [CALayer] { l.removeAllAnimations() }
        animWidth = bounds.width
        guard let m = model else { return }
        switch m.state {
        case .needsYou:
            // a slow breathing halo in the agent's own colour (no red, no nudge: several agents
            // usually wait on the user at once, so this must stay calm)
            let s = CABasicAnimation(keyPath: "transform.scale"); s.fromValue = 0.7; s.toValue = 1.8
            let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 0.5; o.toValue = 0
            let g = CAAnimationGroup(); g.animations = [s, o]; g.duration = 2.6
            g.timingFunction = CAMediaTimingFunction(name: .easeOut); g.repeatCount = .infinity
            halo.add(g, forKey: "halo")
        case .working:
            let r = CABasicAnimation(keyPath: "transform.rotation.z")
            r.fromValue = 0; r.toValue = -2 * Double.pi   // clockwise on screen
            r.duration = 1.1; r.repeatCount = .infinity
            ring.add(r, forKey: "spin")
            if capStyle != .dot {
                let w = bounds.width
                let sw = CAKeyframeAnimation(keyPath: "transform.translation.x")
                sw.values = [-w, w, w]; sw.keyTimes = [0, 0.6, 1]
                sw.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear)]
                sw.duration = 2.4; sw.repeatCount = .infinity
                sweep.add(sw, forKey: "sweep")
            }
        case .waiting:
            dot.add(blink(2.2), forKey: "blink")
        case .stuck, .justFinished, .idle:
            break
        }
    }

    private func blink(_ d: CFTimeInterval) -> CAAnimation {
        let b = CAKeyframeAnimation(keyPath: "opacity")
        b.values = [1, 0.35, 1]; b.keyTimes = [0, 0.5, 1]
        b.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        b.duration = d; b.repeatCount = .infinity
        return b
    }

    /// A capsule that joins a dock already on screen fades in.
    func fadeIn() {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0; a.toValue = 1; a.duration = 0.3
        add(a, forKey: "appear")
    }

    /// Brief press feedback.
    func flash() {
        let a = CABasicAnimation(keyPath: "transform.scale")
        a.fromValue = 0.96; a.toValue = 1; a.duration = 0.18
        add(a, forKey: "press")
    }
}
