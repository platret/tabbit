import AppKit
import SwiftUI

/// Turns a `BunnyPose` into geometry and pixels. The same geometry feeds the live SwiftUI canvas and the
/// cached images (menu bar, previews, reviews), so they always match.
enum BunnyRenderer {
    /// One eye: the logo's pill (squashed while blinking) or, once closed and bent, a stroked line.
    enum Eye: Equatable {
        /// A rounded rect with fully rounded ends, in canvas units.
        case pill(CGRect)
        /// A centre line through three points, stroked with round caps and joins; `curved` draws it as one
        /// smooth arc through the middle point (happy), otherwise as two straight legs (> <).
        case line(CGPoint, CGPoint, CGPoint, width: CGFloat, curved: Bool)
    }

    // MARK: Geometry

    /// Canvas units → `rect`, with the pose's tilt, squash/stretch, scale and jump applied.
    static func transform(for pose: BunnyPose, rig: TabbitMarkRig, in rect: CGRect) -> CGAffineTransform {
        let head = rig.head
        let chin = CGPoint(x: head.x, y: head.y + rig.headRadius)
        let tilt = CGAffineTransform(translationX: -head.x, y: -head.y)
            .concatenating(CGAffineTransform(rotationAngle: pose.tilt * .pi / 180))
            .concatenating(CGAffineTransform(translationX: head.x, y: head.y))
        let scale = pose.scale * LopEars.scale(droop: pose.droop)
        let sy = scale * (1 + pose.stretch)
        let sx = scale * (1 - pose.stretch * 0.6)
        let squash = CGAffineTransform(translationX: -chin.x, y: -chin.y)
            .concatenating(CGAffineTransform(scaleX: sx, y: sy))
            .concatenating(CGAffineTransform(translationX: chin.x + LopEars.shift(droop: pose.droop, rig: rig),
                                             y: chin.y - pose.lift * rig.canvas))
        return tilt.concatenating(squash).concatenating(rig.fitting(rect))
    }

    /// The outline (no eyes) in canvas units.
    static func outline(for pose: BunnyPose, rig: TabbitMarkRig) -> CGPath {
        pose.droop > 0 ? LopEars.outline(droop: pose.droop, rig: rig)
            : rig.outline(rightEar: pose.rightEar, leftEar: pose.leftEar)
    }

    /// Both eyes in canvas units, left then right. `weight` is the closed-eye thickness as a fraction of an
    /// open eye's width (see `BunnyStyle.closedEyeWeight`).
    static func eyes(for pose: BunnyPose, rig: TabbitMarkRig, weight: CGFloat = 0.56) -> [Eye] {
        let open = min(max(pose.eyeOpen, 0), 1)
        let bend = min(max(1 - open / 0.2, 0), 1)       // closed shapes only bend once the eye is nearly shut
        let smile = min(max(pose.smile, 0), 1) * bend
        let wince = min(max(pose.wince, 0), 1) * bend
        let lookX = min(max(pose.lookX, -1.2), 1.2), lookY = min(max(pose.lookY, -1.2), 1.2)

        let squint = min(max(pose.squint, 0), 1)
        return rig.eyes.enumerated().map { index, r in
            // the squint squashes the right eye only, never past half open
            let open = index == 1 ? open * (1 - squint) : open
            let closedHeight = r.width * weight
            let closedWidth = r.width * 1.35
            let w = closedWidth + (r.width - closedWidth) * open
            let h = closedHeight + (r.height - closedHeight) * open
            // Gaze moves the eyes far enough to read at small sizes: up to 30 % of the eye spacing sideways,
            // a third of an eye's height up and down (still well inside the head).
            let cx = r.midX + lookX * r.width * 0.6
            let cy = r.midY + lookY * r.height * 0.32 + (r.height - h) * 0.16
            guard smile + wince > 0.001, w > h else {
                return .pill(CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h))
            }
            let half = (w - h) / 2
            var p0 = CGPoint(x: cx - half, y: cy), p1 = CGPoint(x: cx, y: cy), p2 = CGPoint(x: cx + half, y: cy)
            // happy ^: the ends drop, the middle rises
            let rise = r.height * 0.2 * smile
            p0.y += rise * 0.55; p2.y += rise * 0.55; p1.y -= rise * 0.75
            // > < : the apex points at the other eye
            if wince > 0 {
                let side: CGFloat = index == 0 ? 1 : -1
                let spread = r.height * 0.21
                func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
                    CGPoint(x: a.x + (b.x - a.x) * wince, y: a.y + (b.y - a.y) * wince)
                }
                p0 = mix(p0, CGPoint(x: cx - side * half * 0.8, y: cy - spread))
                p1 = mix(p1, CGPoint(x: cx + side * half * 0.8, y: cy))
                p2 = mix(p2, CGPoint(x: cx - side * half * 0.8, y: cy + spread))
            }
            return .line(p0, p1, p2, width: h, curved: wince <= smile)
        }
    }

    static func path(for eye: Eye) -> CGPath {
        switch eye {
        case .pill(let r):
            return CGPath(roundedRect: r, cornerWidth: min(r.width, r.height) / 2, cornerHeight: min(r.width, r.height) / 2,
                          transform: nil)
        case let .line(p0, p1, p2, _, curved):
            let path = CGMutablePath()
            path.move(to: p0)
            if curved {
                // quadratic through p1 at its middle
                let control = CGPoint(x: 2 * p1.x - (p0.x + p2.x) / 2, y: 2 * p1.y - (p0.y + p2.y) / 2)
                path.addQuadCurve(to: p2, control: control)
            } else {
                path.addLine(to: p1)
                path.addLine(to: p2)
            }
            return path
        }
    }

    // MARK: Drawing

    /// Draws into a SwiftUI canvas. Cut-out eyes use `.destinationOut` inside a layer of their own, so
    /// whatever is behind the bunny shows through them; painted eyes are simply filled on top.
    static func draw(_ pose: BunnyPose, rig: TabbitMarkRig, style: BunnyStyle, in rect: CGRect,
                     context: inout GraphicsContext) {
        let shading: GraphicsContext.Shading
        switch style {
        case .badge(let color), .painted(let color, _): shading = .color(color)
        case .white: shading = .color(.white)
        case .template: shading = .foreground
        }
        let eyeShading: GraphicsContext.Shading
        switch style.eyeFill {
        case .cutout: eyeShading = .color(.black)
        case .solid(let color): eyeShading = .color(color)
        }
        let transform = transform(for: pose, rig: rig, in: rect)
        context.drawLayer { gc in
            gc.concatenate(transform)
            gc.fill(Path(outline(for: pose, rig: rig)), with: shading)
            if style.eyeFill == .cutout { gc.blendMode = .destinationOut }
            for eye in eyes(for: pose, rig: rig, weight: style.closedEyeWeight) {
                switch eye {
                case .pill:
                    gc.fill(Path(path(for: eye)), with: eyeShading)
                case let .line(_, _, _, width, _):
                    gc.stroke(Path(path(for: eye)), with: eyeShading,
                              style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    /// Draws into a Core Graphics context whose y axis points down (flip a bitmap context first).
    /// Without `eyeColor` the eyes are cut with `.destinationOut`, so use an offscreen context.
    static func draw(_ pose: BunnyPose, rig: TabbitMarkRig, color: CGColor, eyeColor: CGColor? = nil, weight: CGFloat,
                     in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.concatenate(transform(for: pose, rig: rig, in: rect))
        context.addPath(outline(for: pose, rig: rig))
        context.setFillColor(color)
        context.fillPath()
        if eyeColor == nil { context.setBlendMode(.destinationOut) }
        context.setFillColor(eyeColor ?? .black)
        context.setStrokeColor(eyeColor ?? .black)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for eye in eyes(for: pose, rig: rig, weight: weight) {
            context.addPath(path(for: eye))
            switch eye {
            case .pill: context.fillPath()
            case let .line(_, _, _, width, _):
                context.setLineWidth(width)
                context.strokePath()
            }
        }
        context.restoreGState()
    }

    // MARK: Images

    /// A bitmap of the pose, `size` points square, at the given pixel scale. Template style draws black.
    /// The bunny is drawn in the middle `size`; hops and tilts may poke out of it, so pass a larger `canvas`
    /// (in points, ≥ size) to keep them.
    static func cgImage(pose: BunnyPose, size: CGFloat, canvas: CGFloat? = nil, scale: CGFloat = 2,
                        style: BunnyStyle = .orange, rig: TabbitMarkRig = .badge) -> CGImage? {
        let side = max(canvas ?? size, size)
        let pixels = Int((side * scale).rounded())
        guard pixels > 0,
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        let rect = CGRect(x: (side - size) / 2, y: (side - size) / 2, width: size, height: size)
        var eyeColor: CGColor?
        if case .solid(let color) = style.eyeFill { eyeColor = cgColor(color) }
        draw(pose, rig: rig, color: cgColor(for: style), eyeColor: eyeColor, weight: style.closedEyeWeight, in: rect,
             context: context)
        return context.makeImage()
    }

    /// An `NSImage` of the pose with 1x and 2x pixels, `size` points square.
    static func image(pose: BunnyPose, size: CGFloat, canvas: CGFloat? = nil, style: BunnyStyle = .orange,
                      rig: TabbitMarkRig = .badge) -> NSImage {
        let side = max(canvas ?? size, size)
        let image = NSImage(size: NSSize(width: side, height: side))
        for scale in [1, 2] as [CGFloat] {
            if let cg = cgImage(pose: pose, size: size, canvas: side, scale: scale, style: style, rig: rig) {
                let rep = NSBitmapImageRep(cgImage: cg)
                rep.size = NSSize(width: side, height: side)
                image.addRepresentation(rep)
            }
        }
        return image
    }

    /// An `NSImage` of a mood's signature pose (looks the same as a `.still` `BunnyView`).
    static func image(mood: BunnyMood, size: CGFloat, style: BunnyStyle = .orange, rig: TabbitMarkRig = .badge) -> NSImage {
        image(pose: mood.signaturePose, size: size, style: style, rig: rig)
    }

    /// PNG bytes of a pose (e.g. to write review sheets from a test or a playground).
    static func pngData(pose: BunnyPose, size: CGFloat, scale: CGFloat = 2, style: BunnyStyle = .orange,
                        rig: TabbitMarkRig = .badge) -> Data? {
        guard let cg = cgImage(pose: pose, size: size, canvas: size * 1.25, scale: scale, style: style, rig: rig) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    /// PNG bytes of a mood's signature pose.
    static func pngData(mood: BunnyMood, size: CGFloat, scale: CGFloat = 2, style: BunnyStyle = .orange,
                        rig: TabbitMarkRig = .badge) -> Data? {
        pngData(pose: mood.signaturePose, size: size, scale: scale, style: style, rig: rig)
    }

    private static func cgColor(for style: BunnyStyle) -> CGColor {
        switch style {
        case .badge(let color), .painted(let color, _): cgColor(color)
        case .white: CGColor(gray: 1, alpha: 1)
        case .template: CGColor(gray: 0, alpha: 1)
        }
    }

    private static func cgColor(_ color: Color) -> CGColor {
        NSColor(color).usingColorSpace(.sRGB)?.cgColor ?? NSColor.orange.cgColor
    }
}
