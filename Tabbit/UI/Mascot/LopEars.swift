import CoreGraphics

/// The bunny with its ears down: the menu bar icon while Tabbit sleeps.
///
/// The rig only leans the ears a few degrees, which nobody sees at 18 points. So once `BunnyPose.droop` is above 0 the
/// outline is put together from the head circle and two ears, each a thick round line along a curve. The curves start
/// where the logo's ears stand and end hanging on both sides of the head. Everything is measured from the head's
/// centre in head radii, taken from the menu bar mark, the only one that sleeps this way.
enum LopEars {
    /// One ear's centre line: a quadratic curve from the head to the tip.
    private struct Ear {
        var root: CGPoint
        var control: CGPoint
        var tip: CGPoint

        func mixed(with other: Ear, _ t: CGFloat) -> Ear {
            Ear(root: LopEars.mix(root, other.root, t), control: LopEars.mix(control, other.control, t),
                tip: LopEars.mix(tip, other.tip, t))
        }

        var mirrored: Ear {
            func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: -p.x, y: p.y) }
            return Ear(root: flip(root), control: flip(control), tip: flip(tip))
        }
    }

    private static let leftUp = Ear(root: CGPoint(x: -0.677, y: 0), control: CGPoint(x: -0.677, y: -0.764),
                                    tip: CGPoint(x: -0.677, y: -1.524))
    private static let rightUp = Ear(root: CGPoint(x: 0.245, y: -0.441), control: CGPoint(x: 0.591, y: -1.04),
                                     tip: CGPoint(x: 0.942, y: -1.634))
    private static let leftDown = Ear(root: CGPoint(x: -0.401, y: -0.694), control: CGPoint(x: -1.323, y: -1.04),
                                      tip: CGPoint(x: -1.507, y: 0.055))
    private static let widthUp: CGFloat = 0.646
    private static let widthDown: CGFloat = 0.53

    /// Hanging ears are wider than the canvas, so the whole bunny gets a little smaller as they come down.
    static func scale(droop: CGFloat) -> CGFloat { mix(1, 0.88, clamped(droop)) }

    /// The logo's head sits left of the middle to leave room for the tilted ear. With an ear on each side it moves
    /// to the middle: the shift in canvas units.
    static func shift(droop: CGFloat, rig: TabbitMarkRig) -> CGFloat {
        (rig.canvas / 2 - rig.head.x) * clamped(droop)
    }

    /// Head and ears as one outline (no eyes), in canvas units.
    static func outline(droop: CGFloat, rig: TabbitMarkRig) -> CGPath {
        let t = clamped(droop), radius = rig.headRadius
        let head = CGPath(ellipseIn: CGRect(x: rig.head.x - radius, y: rig.head.y - radius,
                                            width: radius * 2, height: radius * 2), transform: nil)
        let ears = [leftUp.mixed(with: leftDown, t), rightUp.mixed(with: leftDown.mirrored, t)]
        return ears.reduce(head) { outline, ear in
            let line = CGMutablePath()
            func onCanvas(_ p: CGPoint) -> CGPoint { CGPoint(x: rig.head.x + p.x * radius, y: rig.head.y + p.y * radius) }
            line.move(to: onCanvas(ear.root))
            line.addQuadCurve(to: onCanvas(ear.tip), control: onCanvas(ear.control))
            return outline.union(line.copy(strokingWithWidth: mix(widthUp, widthDown, t) * radius, lineCap: .round,
                                           lineJoin: .round, miterLimit: 10))
        }
    }

    private static func clamped(_ value: CGFloat) -> CGFloat { min(max(value, 0), 1) }
    private static func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    private static func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: mix(a.x, b.x, t), y: mix(a.y, b.y, t))
    }
}
