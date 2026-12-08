import AVFoundation
import Observation

enum PreviewSource: Equatable, Sendable {
    case chapter(UUID)
    case selection(UUID)
    case original(String)
    case suggestion(String)
}

/// Plays the clips of a voice preview one after another.
@MainActor
@Observable
final class PreviewPlayer {
    private(set) var source: PreviewSource?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// Starts the first clip right away; `onError` reports a later clip that cannot be played.
    func play(_ clips: [URL], source: PreviewSource, onError: @escaping @MainActor (Error) -> Void) throws {
        stop()
        guard let first = clips.first else { throw StudioError.localized("Die Hörprobe enthält keinen Sprechtext.") }
        try playClip(first)
        self.source = source
        timer = Task { [weak self] in
            var remaining = clips.dropFirst().makeIterator()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let self else { return }
                if self.player?.isPlaying != true {
                    guard let next = remaining.next() else {
                        self.stop()
                        return
                    }
                    do { try self.playClip(next) }
                    catch {
                        onError(error)
                        self.stop()
                        return
                    }
                }
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        player?.stop()
        player = nil
        source = nil
    }

    private func playClip(_ url: URL) throws {
        let audio = try AVAudioPlayer(contentsOf: url)
        guard audio.play() else { throw StudioError.localized("Die Hörprobe konnte nicht abgespielt werden.") }
        player = audio
    }
}
