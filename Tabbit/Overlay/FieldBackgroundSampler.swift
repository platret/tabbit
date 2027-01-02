import AppKit
import OSLog
import ScreenCaptureKit

/// Tells light fields from dark ones by sampling the screen next to the caret.
///
/// Optional: it runs only when Screen Recording is granted and on macOS 15.2+, samples each field once,
/// keeps nothing but the resulting light/dark answer, and never blocks the main thread.
/// Without it the overlay follows the system appearance.
@MainActor
final class FieldBackgroundSampler {
    struct FieldKey: Hashable {
        let pid: pid_t
        let frame: [Int]

        init?(_ field: FieldSnapshot) {
            guard let frame = field.fieldFrame else { return nil }
            pid = field.pid
            self.frame = [frame.minX, frame.minY, frame.width, frame.height].map { Int($0.rounded()) }
        }
    }

    private struct Sample {
        let scheme: OverlayScheme
        /// The system appearance when sampled; a change invalidates the sample, since apps restyle with it.
        let systemIsDark: Bool
    }

    private static let maxCachedFields = 32

    private var samples: [FieldKey: Sample] = [:]
    private var inFlight: Set<FieldKey> = []

    func cachedScheme(for field: FieldSnapshot, systemIsDark: Bool) -> OverlayScheme? {
        guard let key = FieldKey(field), let sample = samples[key], sample.systemIsDark == systemIsDark else {
            return nil
        }
        return sample.scheme
    }

    /// Starts sampling the field's background unless an answer is cached or on its way.
    /// `onSampled` runs on the main actor with the field's key once a new answer is cached.
    func sampleIfNeeded(for field: FieldSnapshot, systemIsDark: Bool,
                        onSampled: @escaping @MainActor @Sendable (FieldKey) -> Void) {
        guard #available(macOS 15.2, *),
              let key = FieldKey(field),
              !inFlight.contains(key),
              cachedScheme(for: field, systemIsDark: systemIsDark) == nil,
              let caret = field.caretRect,
              let rect = Self.sampleRect(caret: caret, field: field.fieldFrame),
              CGPreflightScreenCaptureAccess()
        else { return }

        inFlight.insert(key)
        SCScreenshotManager.captureImage(in: rect) { [weak self] image, error in
            if let error {
                OverlayLog.logger.debug("Background sample failed: \(error.localizedDescription, privacy: .public)")
            }
            let luminance = image.flatMap(BackgroundLuminance.dominant(in:))
            Task { @MainActor in
                self?.finishSample(key: key, luminance: luminance, systemIsDark: systemIsDark, onSampled: onSampled)
            }
        }
    }

    /// The strip of the caret line just left of the caret, inside the field (Quartz coordinates).
    /// It is mostly field background, and the overlay never covers it. nil when the strip is too small.
    nonisolated static func sampleRect(caret: CGRect, field: CGRect?) -> CGRect? {
        let maxWidth: CGFloat = 40
        let left = max(caret.minX - maxWidth, (field?.minX ?? -.infinity) + 2)
        let right = caret.minX - 1
        guard right - left >= 4, caret.height >= 4 else { return nil }
        return CGRect(x: left, y: caret.minY, width: right - left, height: caret.height)
    }

    private func finishSample(key: FieldKey, luminance: Double?, systemIsDark: Bool, onSampled: (FieldKey) -> Void) {
        inFlight.remove(key)
        guard let luminance else { return }
        if samples.count >= Self.maxCachedFields {
            samples.removeAll(keepingCapacity: true)
        }
        samples[key] = Sample(
            scheme: OverlayScheme.resolve(backgroundLuminance: luminance, systemIsDark: systemIsDark),
            systemIsDark: systemIsDark
        )
        onSampled(key)
    }
}

/// Finds the background brightness of a small screen sample.
enum BackgroundLuminance {
    private static let bucketCount = 16

    /// Relative luminance (0...1) of the most common brightness in RGBA pixels. Taking the most common
    /// bucket rather than the mean ignores the thin glyphs of the text drawn over the background.
    static func dominant(inRGBA bytes: [UInt8]) -> Double? {
        let pixelCount = bytes.count / 4
        guard pixelCount > 0 else { return nil }

        var counts = [Int](repeating: 0, count: bucketCount)
        var sums = [Double](repeating: 0, count: bucketCount)
        for pixel in 0..<pixelCount {
            let offset = pixel * 4
            let luminance = (0.2126 * Double(bytes[offset])
                + 0.7152 * Double(bytes[offset + 1])
                + 0.0722 * Double(bytes[offset + 2])) / 255
            let bucket = min(Int(luminance * Double(bucketCount)), bucketCount - 1)
            counts[bucket] += 1
            sums[bucket] += luminance
        }
        guard let best = counts.indices.max(by: { counts[$0] < counts[$1] }) else { return nil }
        return sums[best] / Double(counts[best])
    }

    static func dominant(in image: CGImage) -> Double? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? dominant(inRGBA: bytes) : nil
    }
}

enum OverlayLog {
    static let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Overlay")
}
