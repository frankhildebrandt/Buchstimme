import AppKit
import SwiftUI

struct StudioActivity {
    enum Kind {
        case general, importing, loading, speaking, writing, preparing
    }

    var titleKey: String
    var loadingModel: VoiceModel?
    var detail: ((AppLanguage) -> String)?
    var fraction: Double?
    var kind = Kind.general
    /// Estimated end of the current phase.
    var finish: Date?
    /// Spoken audio per second of computing time.
    var speed: Double?
    var cancelling = false
    var concurrentPreparation: ((AppLanguage) -> String)?

    var title: String { title(in: .current) }

    func title(in language: AppLanguage) -> String {
        if let loadingModel { return language.text(titleKey, loadingModel.label(in: language)) }
        return language.text(titleKey)
    }
}

/// Estimates the remaining time from recent progress, so earlier, faster or slower phases do not distort it.
struct ProgressEstimator {
    private var phase: String?
    private var samples: [(time: Date, value: Double)] = []
    private var smoothed: Date?

    mutating func reset() {
        phase = nil
        samples = []
        smoothed = nil
    }

    mutating func finish(phase: String, done: Double, total: Double, now: Date = .now) -> Date? {
        if phase != self.phase { reset(); self.phase = phase }
        guard total > 0 else { return nil }
        let value = min(1, max(0, done / total))
        if samples.last?.value != value { samples.append((now, value)) }
        while samples.count > 2, now.timeIntervalSince(samples[1].time) > 180 { samples.removeFirst() }
        guard let first = samples.first, let last = samples.last else { return nil }
        let span = last.time.timeIntervalSince(first.time)
        guard span >= 6, last.value > first.value, value < 1 else { return value >= 1 ? now : nil }
        let rate = (last.value - first.value) / span
        let estimate = last.time.addingTimeInterval((1 - value) / rate)
        if let smoothed {
            let blended = smoothed.timeIntervalSinceReferenceDate * 0.65 + estimate.timeIntervalSinceReferenceDate * 0.35
            self.smoothed = Date(timeIntervalSinceReferenceDate: blended)
        } else {
            smoothed = estimate
        }
        return smoothed
    }
}

struct ActivityPanel: View {
    @Environment(\.appLanguage) private var appLanguage
    let activity: StudioActivity
    let started: Date?
    var compact = false
    let cancel: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ActivitySymbol(kind: activity.kind)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(activity.title(in: appLanguage))
                        .fontWeight(.semibold)
                    if let detail = activity.detail?(appLanguage) {
                        Text(detail)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if let fraction = activity.fraction {
                        Text(fraction, format: .percent.precision(.fractionLength(0)).locale(appLanguage.locale))
                            .monospacedDigit()
                            .fontWeight(.semibold)
                            .contentTransition(.numericText(value: fraction))
                            .animation(.snappy, value: fraction)
                    }
                }
                Group {
                    if let fraction = activity.fraction {
                        ProgressView(value: min(1, max(0, fraction)))
                            .animation(.easeOut(duration: 0.45), value: fraction)
                    } else {
                        ProgressView()
                    }
                }
                .progressViewStyle(.linear)
                .tint(activity.cancelling ? .secondary : .accentColor)
                .accessibilityLabel(activity.title(in: appLanguage))
                if let preparation = activity.concurrentPreparation?(appLanguage) {
                    Text(appLanguage.text("Parallel in Aufbereitung: %@", preparation))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).help(preparation)
                }
                if !compact { timing }
            }
            .font(.callout)
            Button(appLanguage.text(activity.cancelling ? "Wird unterbrochen …" : "Unterbrechen"), action: cancel)
                .disabled(activity.cancelling)
                .help(appLanguage.text("Vorgang unterbrechen (⌘.)"))
        }
        .padding(.vertical, compact ? 9 : 11)
        .padding(.horizontal, 16)
    }

    private var timing: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 14) {
                if let started {
                    Label(Formatting.clock(context.date.timeIntervalSince(started)), systemImage: "clock")
                        .help(appLanguage.text("Bisherige Dauer"))
                }
                if let finish = activity.finish {
                    let remaining = finish.timeIntervalSince(context.date)
                    let time = finish.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                                                 locale: appLanguage.locale))
                    Text(remaining > 1
                         ? appLanguage.text("Noch %@", Formatting.duration(remaining, approximate: true, language: appLanguage))
                         : appLanguage.text("Gleich fertig"))
                        .help(appLanguage.text("Fertig voraussichtlich um %@ Uhr", time))
                } else if activity.fraction != nil && activity.kind == .speaking {
                    Text(appLanguage.text("Restzeit wird berechnet …"))
                }
                Spacer(minLength: 0)
                if let speed = activity.speed {
                    Text(appLanguage.text("%@× Echtzeit", Formatting.decimal(speed, digits: 1, language: appLanguage)))
                        .help(appLanguage.text("Gesprochene Audiodauer pro Sekunde Rechenzeit"))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .labelStyle(.titleAndIcon)
        }
    }
}

private struct ActivitySymbol: View {
    let kind: StudioActivity.Kind

    var body: some View {
        Group {
            switch kind {
            case .speaking:
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative.dimInactiveLayers.nonReversing, options: .repeating)
            case .loading:
                Image(systemName: "arrow.down.circle")
                    .symbolEffect(.pulse, options: .repeating)
            case .preparing:
                Image(systemName: "text.badge.checkmark")
                    .symbolEffect(.pulse, options: .repeating)
            case .writing:
                Image(systemName: "square.and.arrow.down")
                    .symbolEffect(.pulse, options: .repeating)
            case .importing:
                Image(systemName: "book")
                    .symbolEffect(.pulse, options: .repeating)
            case .general:
                Image(systemName: "gearshape")
                    .symbolEffect(.pulse, options: .repeating)
            }
        }
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(.tint)
        .frame(width: 34, height: 34)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityHidden(true)
    }
}

/// Shows the progress of long tasks on the app's Dock icon.
@MainActor
enum DockProgress {
    private static var view: DockProgressView?

    static func show(_ fraction: Double?) {
        let tile = NSApp.dockTile
        guard let fraction else {
            if view != nil {
                tile.contentView = nil
                view = nil
                tile.display()
            }
            return
        }
        let current: DockProgressView
        if let view {
            current = view
        } else {
            current = DockProgressView(frame: NSRect(origin: .zero, size: tile.size))
            tile.contentView = current
            view = current
        }
        let value = min(1, max(0, fraction))
        guard abs(current.fraction - value) >= 0.005 || value == 0 else { return }
        current.fraction = value
        tile.display()
    }
}

private final class DockProgressView: NSView {
    var fraction = 0.0

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        let track = NSRect(x: bounds.width * 0.12, y: bounds.height * 0.1, width: bounds.width * 0.76, height: bounds.height * 0.1)
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
        var bar = track.insetBy(dx: 2.5, dy: 2.5)
        bar.size.width = max(bar.height, bar.width * fraction)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: bar, xRadius: bar.height / 2, yRadius: bar.height / 2).fill()
    }
}

struct ExportResult: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let author: String
    let cover: Data?
    let duration: TimeInterval
    let chapters: Int
    let bytes: Int64
    var addedToBooks: Bool
    var booksError: String?
}

struct ExportCompletionView: View {
    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: EditorModel
    let result: ExportResult
    @State private var handingOff = false
    @State private var retryError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label(appLanguage.text("Hörbuch fertig"), systemImage: "checkmark.circle.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary, .green)
            HStack(alignment: .top, spacing: 18) {
                BookCover(data: result.cover, width: 104, height: 140)
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                VStack(alignment: .leading, spacing: 6) {
                    Text(result.title)
                        .font(.system(size: 21, weight: .semibold, design: .serif))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    if !result.author.isEmpty {
                        Text(result.author).font(.title3).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 14) {
                        Label(Formatting.duration(result.duration, language: appLanguage), systemImage: "clock")
                        Label(Formatting.bytes(result.bytes, language: appLanguage), systemImage: "internaldrive")
                        Label(result.chapters == 1
                              ? appLanguage.text("1 Kapitel")
                              : appLanguage.text("%lld Kapitel", result.chapters),
                              systemImage: "list.bullet")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
                    Text(result.url.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .padding(.top, 2)
                    if result.addedToBooks {
                        Label(appLanguage.text("An Apple Bücher übergeben"), systemImage: "books.vertical.fill")
                            .font(.callout)
                            .foregroundStyle(.tint)
                            .padding(.top, 4)
                    } else if let message = retryError ?? result.booksError {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack {
                Button(appLanguage.text("Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([result.url]) }
                Spacer()
                if result.addedToBooks {
                    Button(appLanguage.text("Fertig")) { dismiss() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(appLanguage.text("Fertig")) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button {
                        handingOff = true
                        Task {
                            defer { handingOff = false }
                            do {
                                try await model.handOffToBooks(result.url)
                                model.showNotice("Hörbuch an Apple Bücher übergeben.")
                                dismiss()
                            } catch {
                                retryError = error.localizedDescription
                            }
                        }
                    } label: {
                        Label(appLanguage.text(result.booksError != nil || retryError != nil
                                               ? "Übergabe erneut versuchen" : "Zu Apple Bücher hinzufügen"),
                              systemImage: "books.vertical")
                    }
                    .disabled(handingOff)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}
