import AppKit
import Observation
import SwiftUI
import XCTest
@testable import Tabbit

final class MascotRigTests: XCTestCase {
    func testRestPoseIsTheShippedBadge() {
        // badge.svg: head circle r 79.9 touching x = 40, stem cap top at y 18.64, forward ear cap reaching x ≈ 221
        let rig = TabbitMarkRig.badge
        let box = rig.outline(rightEar: 0, leftEar: 0).boundingBoxOfPath
        XCTAssertEqual(box.minX, 40, accuracy: 0.05)
        XCTAssertEqual(box.maxY, rig.head.y + rig.headRadius, accuracy: 0.6)
        XCTAssertEqual(rig.eyes, [CGRect(x: 104, y: 140, width: 22, height: 42), CGRect(x: 148, y: 140, width: 22, height: 42)])
        XCTAssertEqual(rig.head.x, 119.9, accuracy: 0.01)
        XCTAssertEqual(rig.headRadius, 79.9, accuracy: 0.01)
    }

    func testMenuBarRigMatchesItsSVG() {
        let rig = TabbitMarkRig.menuBar
        XCTAssertEqual(rig.canvas, 288)
        XCTAssertEqual(rig.eyes.first, CGRect(x: 120, y: 160, width: 24, height: 48))
        XCTAssertEqual(rig.outline(rightEar: 0, leftEar: 0).boundingBoxOfPath.minX, 48, accuracy: 0.05)
    }

    func testSegmentLookup() {
        let stops: [CGFloat] = [-0.4, -0.2, 0, 0.25, 0.5, 0.75, 1]
        XCTAssertEqual(TabbitMarkRig.segment(0, in: stops).0, 1)
        XCTAssertEqual(TabbitMarkRig.segment(0, in: stops).1, 1, accuracy: 1e-9)
        XCTAssertEqual(TabbitMarkRig.segment(0.375, in: stops).0, 3)
        XCTAssertEqual(TabbitMarkRig.segment(0.375, in: stops).1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(TabbitMarkRig.segment(-9, in: stops).0, 0)
        XCTAssertEqual(TabbitMarkRig.segment(-9, in: stops).1, 0, accuracy: 1e-9)
        XCTAssertEqual(TabbitMarkRig.segment(9, in: stops).0, 5)
        XCTAssertEqual(TabbitMarkRig.segment(9, in: stops).1, 1, accuracy: 1e-9)
    }

    func testMorphIsContinuousAndStaysOnCanvas() {
        for rig in [TabbitMarkRig.badge, .menuBar] {
            var previous: CGRect?
            for step in 0...70 {
                let u = -0.45 + CGFloat(step) * 0.0207
                for t in stride(from: -0.3, through: 1.05, by: 0.27) {
                    let box = rig.outline(rightEar: u, leftEar: CGFloat(t)).boundingBoxOfPath
                    XCTAssertGreaterThan(box.minX, -1)
                    XCTAssertGreaterThan(box.minY, -1)
                    XCTAssertLessThan(box.maxX, rig.canvas + 1)
                    XCTAssertLessThan(box.maxY, rig.canvas + 1)
                }
                let box = rig.outline(rightEar: u, leftEar: 0).boundingBoxOfPath
                if let previous {
                    XCTAssertLessThan(abs(box.maxX - previous.maxX) + abs(box.minY - previous.minY), 3, "jump at u=\(u)")
                }
                previous = box
            }
        }
    }

    func testEarsMoveTheRightWay() {
        let rig = TabbitMarkRig.badge
        let rest = rig.outline(rightEar: 0, leftEar: 0).boundingBoxOfPath
        // the clapped ear stands up (taller, less wide), the relaxed one leans out
        XCTAssertLessThan(rig.outline(rightEar: 1, leftEar: 0).boundingBoxOfPath.maxX, rest.maxX - 10)
        XCTAssertGreaterThan(rig.outline(rightEar: -0.4, leftEar: 0).boundingBoxOfPath.maxX, rest.maxX + 5)
        // the stem tilts outward to the left
        XCTAssertLessThan(rig.outline(rightEar: 0, leftEar: 1).boundingBoxOfPath.minX, rest.minX - 10)
    }

    func testLogoShapeKeepsEyes() {
        let path = TabbitMarkShape(rig: .badge, clap: 0).path(in: CGRect(x: 0, y: 0, width: 256, height: 256))
        XCTAssertFalse(path.contains(CGPoint(x: 115, y: 161), eoFill: true), "eye is a hole")
        XCTAssertTrue(path.contains(CGPoint(x: 137, y: 161), eoFill: true), "between the eyes is ink")
    }
}

final class MascotAnimatorTests: XCTestCase {
    private func settled(_ mood: BunnyMood, breathes: Bool = false, blinks: Bool = false) -> BunnyPose {
        let animator = BunnyAnimator(mood: .idle, breathes: breathes, blinks: blinks, seed: 7)
        _ = animator.pose(at: 0)
        animator.set(mood: mood, at: 0)
        var pose = BunnyPose.rest
        for frame in 1...(60 * 4) { pose = animator.pose(at: Double(frame) / 60) }   // frame by frame, like a view
        return pose
    }

    func testIdleWithoutLoopsIsExactlyTheLogo() {
        let animator = BunnyAnimator(mood: .idle, breathes: false, blinks: false, seed: 1)
        XCTAssertEqual(animator.pose(at: 100), .rest)
        XCTAssertEqual(animator.pose(at: 105), .rest)
        XCTAssertFalse(animator.isBusy(at: 105))
    }

    func testEveryMoodSettlesOnItsHeldPose() {
        for mood in BunnyMood.allCases {
            let pose = settled(mood)
            let held = mood.heldPose
            XCTAssertEqual(pose.rightEar, held.rightEar, accuracy: 0.01, mood.name)
            XCTAssertEqual(pose.leftEar, held.leftEar, accuracy: 0.01, mood.name)
            XCTAssertEqual(pose.eyeOpen, held.eyeOpen, accuracy: 0.01, mood.name)
            XCTAssertEqual(pose.lookX, held.lookX, accuracy: 0.01, mood.name)
            XCTAssertEqual(pose.tilt, held.tilt, accuracy: 0.05, mood.name)
        }
        XCTAssertEqual(settled(.sleepy).eyeOpen, 0, accuracy: 0.01)
        XCTAssertLessThan(settled(.thinking).lookY, -0.9)
        XCTAssertEqual(settled(.curious(.left)).tilt, -8, accuracy: 0.05)
        XCTAssertEqual(settled(.curious(.right)).tilt, 8, accuracy: 0.05)
        XCTAssertEqual(settled(.thinking).squint, 0.3, accuracy: 0.01, "one eye squashed, readable in a still")
        XCTAssertEqual(settled(.happy(.upRight)).lookY, BunnyGaze.upRight.y, accuracy: 0.01)
    }

    func testMoodChangesAreSprungNotJumped() {
        let animator = BunnyAnimator(mood: .idle, breathes: false, blinks: false, seed: 2)
        _ = animator.pose(at: 0)
        animator.set(mood: .sleepy, at: 0)
        var previous = animator.pose(at: 0)
        for frame in 1...60 {
            let pose = animator.pose(at: Double(frame) / 60)
            XCTAssertLessThan(abs(pose.leftEar - previous.leftEar), 0.15, "frame \(frame)")
            XCTAssertLessThan(abs(pose.tilt - previous.tilt), 0.6, "frame \(frame)")
            previous = pose
        }
    }

    func testClapGestureSnapsTheEarIn() {
        let animator = BunnyAnimator(mood: .idle, breathes: false, blinks: false, seed: 3)
        _ = animator.pose(at: 0)
        animator.play(.clap, at: 1)
        XCTAssertEqual(animator.pose(at: 1 + EarClap.snapDuration).rightEar, 1, accuracy: 0.01)
        XCTAssertTrue(animator.isBusy(at: 1.2))
        XCTAssertEqual(animator.pose(at: 2).rightEar, 0, accuracy: 0.001)
        XCTAssertFalse(animator.isBusy(at: 2))
    }

    func testHappyEntranceShowsArcEyesThenReopens() {
        let animator = BunnyAnimator(mood: .idle, breathes: false, blinks: false, seed: 4)
        _ = animator.pose(at: 0)
        animator.set(mood: .happy(), at: 0)
        let mid = animator.pose(at: 0.5)
        XCTAssertLessThan(mid.eyeOpen, 0.05)
        XCTAssertGreaterThan(mid.smile, 0.95)
        let after = animator.pose(at: 3)
        XCTAssertEqual(after.eyeOpen, 1, accuracy: 0.01)
        XCTAssertEqual(after.smile, 0, accuracy: 0.01)
    }

    func testExcitedHopsAndOopsWinces() {
        let excited = BunnyAnimator(mood: .idle, breathes: false, blinks: false, seed: 5)
        _ = excited.pose(at: 0)
        excited.set(mood: .excited, at: 0)
        XCTAssertGreaterThan(excited.pose(at: 0.24).lift, 0.07)

        let oops = BunnyAnimator(mood: .idle, breathes: false, blinks: false, seed: 5)
        _ = oops.pose(at: 0)
        oops.set(mood: .oops, at: 0)
        let wince = oops.pose(at: 0.3)
        XCTAssertGreaterThan(wince.wince, 0.95)
        XCTAssertLessThan(wince.rightEar, -0.3)
    }

    func testSameMoodKindDoesNotReplayButReplayDoes() {
        let animator = BunnyAnimator(mood: .idle, breathes: false, blinks: false, seed: 6)
        _ = animator.pose(at: 0)
        animator.set(mood: .curious(.left), at: 0)
        _ = animator.pose(at: 3)
        XCTAssertFalse(animator.isBusy(at: 3))
        animator.set(mood: .curious(.right), at: 3)
        XCTAssertEqual(animator.pose(at: 3.05).eyeOpen, 1, accuracy: 0.001, "a new gaze does not blink again")
        animator.set(mood: .hello, at: 6)
        XCTAssertGreaterThan(animator.pose(at: 6.25).rightEar, 0.6, "hello waves")
    }

    func testBlinksComeEveryFewSecondsAndBreathingIsGentle() {
        let animator = BunnyAnimator(mood: .idle, breathes: true, blinks: true, seed: 42)
        var closedFrames = 0, minScale: CGFloat = 2, maxScale: CGFloat = 0
        for frame in 0..<(60 * 20) {
            let pose = animator.pose(at: Double(frame) / 60)
            if pose.eyeOpen < 0.3 { closedFrames += 1 }
            minScale = min(minScale, pose.scale)
            maxScale = max(maxScale, pose.scale)
        }
        XCTAssertGreaterThan(closedFrames, 3, "blinked in 20 s")
        XCTAssertLessThan(closedFrames, 60, "but not too often")
        XCTAssertLessThan(maxScale, 1.02)
        XCTAssertGreaterThan(minScale, 0.98)
        XCTAssertGreaterThan(maxScale - minScale, 0.02, "it does breathe")
    }

    func testSeededAnimatorsAreDeterministic() {
        let a = BunnyAnimator(seed: 9), b = BunnyAnimator(seed: 9)
        for frame in 0..<600 {
            XCTAssertEqual(a.pose(at: Double(frame) / 60), b.pose(at: Double(frame) / 60))
        }
    }

    func testGestureCurvesStartAndEndAtRest() {
        for gesture in BunnyGesture.allCases {
            for s in [0.0, gesture.duration - 0.0001] {
                let d = BunnyDelta.of(gesture, at: s)
                XCTAssertEqual(d.lift, 0, accuracy: 0.01, "\(gesture) at \(s)")
                XCTAssertLessThan(abs(d.clap) + abs(d.leftEar) + abs(d.rightEar), 0.1, "\(gesture) at \(s)")
                XCTAssertLessThan(abs(d.stretch), 0.02, "\(gesture) at \(s)")
            }
        }
    }
}

final class MascotRendererTests: XCTestCase {
    func testOpenEyesAreTheLogoPills() {
        let eyes = BunnyRenderer.eyes(for: .rest, rig: .badge)
        XCTAssertEqual(eyes, TabbitMarkRig.badge.eyes.map { BunnyRenderer.Eye.pill($0) })
    }

    func testClosedEyesBecomeLinesArcsAndChevrons() {
        var pose = BunnyPose.rest
        pose.eyeOpen = 0
        guard case .pill(let dash) = BunnyRenderer.eyes(for: pose, rig: .badge)[0] else { return XCTFail("flat dash") }
        XCTAssertGreaterThan(dash.width, dash.height * 2)

        pose.smile = 1
        guard case let .line(p0, p1, _, _, curved) = BunnyRenderer.eyes(for: pose, rig: .badge)[0] else {
            return XCTFail("happy arc")
        }
        XCTAssertTrue(curved)
        XCTAssertLessThan(p1.y, p0.y, "the middle of ^ is higher")

        pose.smile = 0
        pose.wince = 1
        let eyes = BunnyRenderer.eyes(for: pose, rig: .badge)
        guard case let .line(l0, l1, _, _, lCurved) = eyes[0], case let .line(r0, r1, _, _, _) = eyes[1] else {
            return XCTFail("chevrons")
        }
        XCTAssertFalse(lCurved)
        XCTAssertGreaterThan(l1.x, l0.x, "left eye is >")
        XCTAssertLessThan(r1.x, r0.x, "right eye is <")
    }

    func testLookMovesEyesTowardTheGaze() {
        var pose = BunnyPose.rest
        pose.lookX = 1
        pose.lookY = -1
        guard case .pill(let eye) = BunnyRenderer.eyes(for: pose, rig: .badge)[1] else { return XCTFail() }
        XCTAssertGreaterThan(eye.midX, TabbitMarkRig.badge.eyes[1].midX + 5)
        XCTAssertLessThan(eye.midY, TabbitMarkRig.badge.eyes[1].midY - 5)
    }

    func testRestTransformIsTheFit() {
        let rect = CGRect(x: 10, y: 20, width: 128, height: 128)
        let t = BunnyRenderer.transform(for: .rest, rig: .badge, in: rect)
        let p = CGPoint(x: 256, y: 256).applying(t)
        XCTAssertEqual(p.x, 138, accuracy: 1e-6)
        XCTAssertEqual(p.y, 148, accuracy: 1e-6)
    }

    func testImageCutsEyesOut() throws {
        let image = try XCTUnwrap(BunnyRenderer.cgImage(pose: .rest, size: 256, scale: 1))
        let rep = NSBitmapImageRep(cgImage: image)
        XCTAssertEqual(rep.colorAt(x: 115, y: 161)?.alphaComponent ?? 1, 0, accuracy: 0.01, "eye")
        XCTAssertEqual(rep.colorAt(x: 137, y: 161)?.alphaComponent ?? 0, 1, accuracy: 0.01, "face")
        XCTAssertEqual(rep.colorAt(x: 5, y: 5)?.alphaComponent ?? 1, 0, accuracy: 0.01, "background")
    }

    @MainActor
    func testSwiftUIBunnyShowsTheBackgroundThroughItsEyes() throws {
        let view = BunnyPoseView(pose: .rest, size: 256).background(Color.blue)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        let rep = NSBitmapImageRep(cgImage: image)
        let eye = try XCTUnwrap(rep.colorAt(x: 115, y: 161)?.usingColorSpace(.sRGB))
        let face = try XCTUnwrap(rep.colorAt(x: 137, y: 161)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(eye.blueComponent, 0.8, "eye shows the blue background")
        XCTAssertEqual(eye.alphaComponent, 1, accuracy: 0.01)
        XCTAssertGreaterThan(face.redComponent, 0.8, "face is orange")
    }

    @MainActor
    func testMenuBarImagesAreCachedTemplates() {
        let a = MenuBarMarkImages.image(clap: 0, pointSize: 18)
        let b = MenuBarMarkImages.image(clap: 0.001, pointSize: 18)
        XCTAssertTrue(a === b)
        XCTAssertTrue(a.isTemplate)
        let asleep = MenuBarMarkImages.image(clap: 0, sleep: 1, pointSize: 18)
        XCTAssertFalse(a === asleep)
        XCTAssertEqual(MenuBarClapAnimator.pose(clap: 0, sleep: 1).eyeOpen, 0)
        XCTAssertEqual(MenuBarClapAnimator.pose(clap: 1, sleep: 0).rightEar, 1, accuracy: 1e-9)
        XCTAssertEqual(MenuBarClapAnimator.pose(clap: 0, sleep: 0), .rest)
        XCTAssertTrue(MenuBarMarkImages.image(mood: .sleepy, pointSize: 18).isTemplate)
    }

    func testMenuBarWinceFoldsEarsBackAndSqueezesEyes() {
        let pose = MenuBarClapAnimator.pose(sleep: 0, delta: BunnyDelta.of(.wince, at: 0.3))
        XCTAssertLessThan(pose.rightEar, -0.25)
        XCTAssertGreaterThan(pose.leftEar, 0.5)
        XCTAssertLessThan(pose.eyeOpen, 0.05)
        XCTAssertGreaterThan(pose.wince, 0.95)
        let hop = MenuBarClapAnimator.pose(sleep: 0, delta: BunnyDelta.of(.hop, at: 0.24))
        XCTAssertEqual(hop.lift, 0, "the icon never jumps out of the menu bar")
    }

    @MainActor
    func testMenuBarFallsAsleepWhilePausedAndWakesWhenThePauseEnds() {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "MascotTests-\(UUID().uuidString)")!)
        let animator = MenuBarClapAnimator()
        animator.follow(preferences)
        XCTAssertEqual(animator.sleep, 0)

        preferences.pausedUntil = Date().addingTimeInterval(1.2)
        waitUntil { animator.sleep == 1 }
        XCTAssertEqual(animator.current.eyeOpen, 0, accuracy: 1e-9)
        // the pause runs out on its own: no property changes, the icon still wakes up
        waitUntil(timeout: 4) { animator.sleep == 0 }
        XCTAssertEqual(animator.current, .rest)
        let registrations = animator.observationRegistrations
        XCTAssertEqual(registrations, 2, "one at launch, one after pausedUntil changed; the pause timer adds none")

        preferences.suggestionsEnabled = false
        waitUntil { animator.sleep == 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(animator.observationRegistrations, registrations + 1, "each change re-arms exactly once")
    }

    /// The model is freed after a long idle time: the icon sleeps until it is back, though suggestions are on.
    @MainActor
    func testMenuBarSleepsWhileTheModelIsAsleep() {
        let model = NappingModel()
        let preferences = Preferences(defaults: UserDefaults(suiteName: "MascotTests-\(UUID().uuidString)")!)
        let animator = MenuBarClapAnimator()
        animator.follow(preferences, isModelAsleep: { model.isAsleep })
        waitUntil { animator.sleep == 1 }

        model.isAsleep = false
        waitUntil { animator.sleep == 0 }
        XCTAssertEqual(animator.current, .rest)

        preferences.suggestionsEnabled = false
        waitUntil { animator.sleep == 1 }
        model.isAsleep = true
        model.isAsleep = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(animator.sleep, 1, "off is off, also with the model awake")
    }

    /// Asleep, both ears hang beside the head instead of standing up, and the icon still fits its box.
    func testSleepingMenuBarEarsHangDown() {
        let rig = TabbitMarkRig.menuBar
        func bounds(_ sleep: CGFloat) -> CGRect {
            let pose = MenuBarClapAnimator.pose(clap: 0, sleep: sleep)
            let transform = BunnyRenderer.transform(for: pose, rig: rig, in: CGRect(x: 0, y: 0, width: 18, height: 18))
            return BunnyRenderer.outline(for: pose, rig: rig).boundingBoxOfPath.applying(transform)
        }
        let awake = bounds(0), asleep = bounds(1)
        XCTAssertLessThan(awake.minY, 2, "ears up")
        XCTAssertGreaterThan(asleep.minY, 6, "ears down")
        XCTAssertGreaterThan(asleep.width, awake.width, "an ear on each side of the head")
        for sleep in stride(from: 0.0, through: 1, by: 0.1) {
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 18, height: 18).contains(bounds(sleep)), "sleep \(sleep): \(bounds(sleep))")
        }
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(condition(), "timed out", line: line)
    }

    /// Writes review sheets (every mood still, menu bar icons, entrances over time and the SwiftUI gallery)
    /// when TABBIT_MASCOT_SHEET names a folder.
    @MainActor
    func testWritesReviewSheetsWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["TABBIT_MASCOT_SHEET"] else {
            throw XCTSkip("set TABBIT_MASCOT_SHEET=/some/folder to write mascot review PNGs")
        }
        let url = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for style in [("orange", BunnyStyle.orange), ("template", .template)] {
            for mood in BunnyMood.allCases {
                let data = try XCTUnwrap(BunnyRenderer.pngData(mood: mood, size: 128, style: style.1))
                try data.write(to: url.appendingPathComponent("\(style.0)-\(mood.name).png"))
            }
        }
        let gallery = ImageRenderer(content: BunnyGallery().background(Color.white))
        gallery.scale = 2
        if let image = gallery.cgImage, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try data.write(to: url.appendingPathComponent("gallery.png"))
        }
        for mood in BunnyMood.allCases {
            let data = try XCTUnwrap(BunnyRenderer.pngData(pose: mood.signaturePose, size: 18, scale: 2, style: .template,
                                                           rig: .menuBar))
            try data.write(to: url.appendingPathComponent("menubar-\(mood.name).png"))
        }
        for (index, sleep) in stride(from: 0.0, through: 1, by: 0.2).enumerated() {
            for (name, scale) in [("large", 10.0), ("real", 2.0)] {
                let data = try XCTUnwrap(BunnyRenderer.pngData(pose: MenuBarClapAnimator.pose(clap: 0, sleep: sleep), size: 18,
                                                               scale: scale, style: .template, rig: .menuBar))
                try data.write(to: url.appendingPathComponent("sleep-\(name)-\(index).png"))
            }
        }
        for mood in BunnyMood.allCases {
            let animator = BunnyAnimator(mood: .idle, breathes: false, blinks: false, seed: 1)
            _ = animator.pose(at: 0)
            animator.set(mood: mood, at: 0)
            for (index, time) in stride(from: 0.0, through: 1.4, by: 0.1).enumerated() {
                let data = try XCTUnwrap(BunnyRenderer.pngData(pose: animator.pose(at: time), size: 96))
                try data.write(to: url.appendingPathComponent(String(format: "seq-%@-%02d.png", mood.name, index)))
            }
        }
    }
}

/// Stands in for `InferenceService.isAsleep`.
@MainActor
@Observable
private final class NappingModel {
    var isAsleep = true
}
