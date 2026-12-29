import CoreGraphics
import DockCore

/// Chat colours (Claude Code's `/color` names) mapped to a softer palette that reads well on the
/// dark glass. nil (no colour set) is a neutral grey.
extension Palette {
    static func agent(_ c: AgentColor?) -> CGColor { agentRGB(c, 1) }
    static func agentRGB(_ c: AgentColor?, _ a: CGFloat) -> CGColor { agentShade(c, 1, a) }
    /// The agent's colour scaled towards black by `shade` (1 = as is), at alpha `a`.
    static func agentShade(_ c: AgentColor?, _ shade: CGFloat, _ a: CGFloat) -> CGColor {
        let (r, g, b): (CGFloat, CGFloat, CGFloat)
        switch c {
        case .red?: (r, g, b) = (255, 99, 104)
        case .blue?: (r, g, b) = (84, 150, 255)
        case .green?: (r, g, b) = (64, 201, 128)
        case .yellow?: (r, g, b) = (236, 204, 82)
        case .purple?: (r, g, b) = (170, 128, 255)
        case .orange?: (r, g, b) = (255, 158, 74)
        case .pink?: (r, g, b) = (255, 115, 184)
        case .cyan?: (r, g, b) = (54, 208, 224)
        case nil: (r, g, b) = (150, 155, 165)
        }
        return CGColor(srgbRed: r * shade / 255, green: g * shade / 255, blue: b * shade / 255, alpha: a)
    }
    static let neutralBadgeFill = rgba(255, 255, 255, 0.16)
}
