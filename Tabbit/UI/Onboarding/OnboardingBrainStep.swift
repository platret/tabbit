import AppKit
import SwiftUI

// MARK: - Brain

/// Pick the model: the recommended local one first (download with progress), Apple Intelligence when the
/// Mac has it, or a file the user already has.
struct BrainContent: View {
    /// Review renders only: draw the recommended model as if it were in this state.
    var stateOverride: ModelInstallState?
    var advice = ModelAdvice.current
    /// The selected model works already, so a new download must not take its place before it is done.
    var isReady = false

    private let store = ModelStore.shared
    @Bindable private var preferences = Preferences.shared
    @State private var appleStatus = AppleIntelligenceStatus.current
    @State private var estimates: [String: DownloadEstimate] = [:]

    private var offered: [ModelEntry] { OnboardingModelChoice.offered(in: store.catalog, advice: advice, appleIsAvailable: appleStatus.isAvailable) }
    /// Three choices are drawn a little lower, so the notes under them keep their place.
    private var rowHeight: CGFloat { offered.count > 1 && appleStatus.isAvailable ? 64 : 76 }

    var body: some View {
        ZStack(alignment: .topLeading) {
        StageColumn(top: 178) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(offered) { model in
                    localOption(model, recommended: model.id == offered.first?.id)
                        .onboardingEntrance(1)
                }
                if appleStatus.isAvailable {
                    option(selected: stateOverride == nil && preferences.provider == .apple) {
                        VendorBadge(vendor: .apple, size: 34, monochrome: true)
                    } title: {
                        Text("Apple Intelligence")
                    } detail: {
                        Text(tr("Built into macOS. Nothing to download."))
                    } trailing: {
                        if stateOverride == nil && preferences.provider == .apple {
                            readyLabel
                        } else {
                            Button(tr("Use")) { store.selectProvider(.apple) }
                                .buttonStyle(.soft)
                        }
                    }
                    .onboardingEntrance(2)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 11))
                    Text(advice.note(appleIsAvailable: appleStatus.isAvailable))
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .onboardingEntrance(3)
            }
        }
        // Set apart just above the footer: the way out for people who brought their own model.
        StageColumn(top: OnboardingStage.size.height - 66 - 34) {
            HStack(spacing: 6) {
                Text(tr("Already have a .gguf file?"))
                    .foregroundStyle(.secondary)
                Button(tr("Open the models folder")) {
                    store.openFolder()
                    store.refresh()
                }
                .buttonStyle(OnboardingLinkButtonStyle())
            }
            .font(.system(size: 12))
            .padding(.horizontal, 4)
            .onboardingEntrance(3)
        }
        }
        .onAppear {
            store.refresh()
            for model in offered { estimates[model.id] = DownloadEstimate() }
        }
    }

    private var readyLabel: some View {
        Label(tr("Ready"), systemImage: "checkmark.circle.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.positive)
    }

    private func localOption(_ model: ModelEntry, recommended: Bool) -> some View {
        let override: ModelInstallState? = recommended ? stateOverride : stateOverride.map { _ in .notInstalled }
        let state = override ?? store.state(for: model.id)
        let selected = override == .installed
            || (override == nil && preferences.provider == .llama && store.selectedID == model.id)
        return option(selected: selected || (isDownloading(state) && !isReady)) {
            VendorBadge(vendor: model.vendor, size: 34, monochrome: true)
        } title: {
            HStack(spacing: 8) {
                Text(model.name)
                if recommended {
                    Text(tr("Recommended"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(OnboardingPalette.orangeText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(OnboardingPalette.orange.opacity(0.12), in: Capsule())
                }
            }
        } detail: {
            if case .downloading(let progress) = state {
                Text(DownloadEstimate.text(progress: progress, totalBytes: model.sizeBytes,
                                           secondsLeft: estimates[model.id]?.update(progress)))
                    .monospacedDigit()
            } else if case .failed(let message) = state {
                Text(message)
                    .foregroundStyle(OnboardingPalette.orangeText)
                    .help(message)
            } else {
                Text(recommended ? model.detail : "\(ModelCatalog.formattedSize(model.sizeBytes)) · "
                    + (model.id == ModelAdvice.lighterModelID ? tr("the smallest, needs the least memory") : tr("a bit better, a bit slower")))
            }
        } trailing: {
            switch state {
            case .notInstalled, .failed:
                Button(state == .notInstalled ? tr("Download") : tr("Try again")) {
                    store.downloadPick(model.id, keepingCurrent: isReady)
                }
                .modifier(DownloadButtonLook(prominent: recommended && !hasBrain))
            case .downloading(let progress):
                HStack(spacing: 12) {
                    OnboardingProgressBar(value: progress)
                    Button(tr("Cancel")) { store.cancelDownload(model.id) }
                        .buttonStyle(.soft)
                        .fixedSize()
                }
            case .installed:
                if selected {
                    readyLabel
                } else {
                    Button(tr("Use")) { store.select(model.id) }
                        .buttonStyle(.soft)
                }
            }
        }
    }

    /// A brain is ready or on its way, so Continue is the main button and Download steps back.
    private var hasBrain: Bool {
        if stateOverride == nil && preferences.provider == .apple { return appleStatus.isAvailable }
        let state = stateOverride ?? store.state(for: store.selectedID)
        return state == .installed || isDownloading(state)
    }

    private func isDownloading(_ state: ModelInstallState) -> Bool {
        if case .downloading = state { return true }
        return false
    }

    private func option<Leading: View, Title: View, Detail: View, Trailing: View>(
        selected: Bool,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder title: () -> Title,
        @ViewBuilder detail: () -> Detail,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 14) {
            leading()
            VStack(alignment: .leading, spacing: 3) {
                title().font(.system(size: 15, weight: .semibold))
                detail()
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 18)
        .frame(minHeight: rowHeight)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selected ? OnboardingPalette.orange.opacity(0.7) : OnboardingPalette.sheetStroke,
                              lineWidth: selected ? 1.5 : 1)
        }
    }
}

/// One orange button on the page: the recommended model's.
private struct DownloadButtonLook: ViewModifier {
    var prominent: Bool

    func body(content: Content) -> some View {
        if prominent {
            content.buttonStyle(OnboardingPrimaryButtonStyle())
        } else {
            content.buttonStyle(.soft)
        }
    }
}

/// Size and time left of a download, from how fast the progress moved since this step first saw it.
/// A plain class (not observed): updating it while drawing does not invalidate the view.
final class DownloadEstimate {
    private var start: (date: Date, progress: Double)?

    /// Remembers where the download was when first seen (a restart starts over).
    func record(_ progress: Double, now: Date = Date()) {
        if let start, progress >= start.progress { return }
        start = (now, progress)
    }

    /// Records `progress` and returns the seconds left.
    func update(_ progress: Double, now: Date = Date()) -> Double? {
        record(progress, now: now)
        return secondsLeft(progress: progress, now: now)
    }

    /// Seconds left at the speed so far; nil until there is enough to go on.
    func secondsLeft(progress: Double, now: Date = Date()) -> Double? {
        guard let start else { return nil }
        let elapsed = now.timeIntervalSince(start.date), moved = progress - start.progress
        guard elapsed > 2, moved > 0.01 else { return nil }
        return elapsed / moved * (1 - progress)
    }

    /// "1.3 of 3.1 GB · about 2 min left" (sizes in GB below 1 GB too, so the numbers do not jump units).
    static func text(progress: Double, totalBytes: Int64, secondsLeft: Double?) -> String {
        let total = Double(totalBytes) / 1_000_000_000
        let done = total * min(max(progress, 0), 1)
        let size = { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), $0) }
        var text = tr("\(size(done)) of \(size(total)) GB")
        if let secondsLeft {
            let minutes = Int((secondsLeft / 60).rounded())
            text += minutes < 1 ? tr(" · less than a minute left") : tr(" · about \(minutes) min left")
        }
        return text
    }
}
