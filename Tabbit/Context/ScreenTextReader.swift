import CoreGraphics
import Foundation
import os
import ScreenCaptureKit
import Vision

struct ScreenTextRequest: Sendable {
    var pid: pid_t
    var windowTitle: String?
    /// Quartz global coordinates.
    var fieldFrame: CGRect?
    var caretRect: CGRect?
}

protocol ScreenTextReading: Sendable {
    /// Text recognised in the window holding the field, or nil when it cannot be captured.
    func screenText(for request: ScreenTextRequest) async -> VisibleText?
}

/// Captures the focused window with ScreenCaptureKit and reads it with Vision. Images and text stay in memory.
struct ScreenTextReader: ScreenTextReading {
    /// Longest side of the captured image. Retina resolution reads small text well; more only slows recognition.
    var maxPixelLength: CGFloat = 2400
    var minimumConfidence: Float = 0.3

    private static let visionQueue = DispatchQueue(label: "app.tabbit.Tabbit.context.vision", qos: .userInitiated)
    private static let logger = Logger(subsystem: Brand.bundleID, category: "Context")

    func screenText(for request: ScreenTextRequest) async -> VisibleText? {
        let started = ContinuousClock.now
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let window = focusedWindow(in: content.windows, for: request) else { return nil }
            // A desktop-independent window filter captures only that window, so Tabbit's overlay is never in the image.
            let image = try await capture(window)
            let lines = await recognizeLines(in: image, windowFrame: window.frame)
            let text = ScreenTextLayout.visibleText(from: lines, fieldFrame: request.fieldFrame, caretRect: request.caretRect)

            let elapsed = ContextClock.milliseconds(since: started)
            Self.logger.debug("Screen text: \(lines.count) lines, \(text.characterCount) chars, \(elapsed) ms")
            return text.nonEmpty
        } catch {
            Self.logger.debug("Screen capture unavailable (code \((error as NSError).code))")
            return nil
        }
    }

    private func focusedWindow(in windows: [SCWindow], for request: ScreenTextRequest) -> SCWindow? {
        let candidates = windows.map {
            WindowCandidate(
                id: $0.windowID,
                pid: $0.owningApplication?.processID ?? 0,
                layer: $0.windowLayer,
                frame: $0.frame,
                title: $0.title
            )
        }
        let id = WindowMatcher.focusedWindowID(
            among: candidates, pid: request.pid, title: request.windowTitle, fieldFrame: request.fieldFrame
        )
        return windows.first { $0.windowID == id }
    }

    private func capture(_ window: SCWindow) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let size = window.frame.size
        let scale = min(CGFloat(filter.pointPixelScale), maxPixelLength / max(size.width, size.height, 1))

        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(size.width * scale))
        configuration.height = max(1, Int(size.height * scale))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    private func recognizeLines(in image: CGImage, windowFrame: CGRect) async -> [RecognizedLine] {
        let minimumConfidence = minimumConfidence
        return await withCheckedContinuation { continuation in
            Self.visionQueue.async {
                continuation.resume(returning: Self.recognize(image, windowFrame: windowFrame, minimumConfidence: minimumConfidence))
            }
        }
    }

    private static func recognize(_ image: CGImage, windowFrame: CGRect, minimumConfidence: Float) -> [RecognizedLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= minimumConfidence else { return nil }
            let frame = ScreenTextLayout.screenRect(forNormalized: observation.boundingBox, in: windowFrame)
            return RecognizedLine(text: candidate.string, frame: frame)
        }
    }
}
