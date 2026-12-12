import SwiftUI

// MARK: - Optional repository injection

/// Optional environment slot for the media repository. `MiniPlayerBar`'s
/// contract-fixed initializer only receives the audio player, so the full
/// player sheet it presents can only offer lecture bookmarks when RootView
/// (or any ancestor) injects the repository:
///
///     MiniPlayerBar(audioPlayer: dependencies.audioPlayer)
///         .environment(\.diMediaRepository, dependencies.mediaRepository)
///
/// Without the injection the bar and sheet still work fully; only the
/// bookmarks section is omitted.
private struct DIMediaRepositoryKey: EnvironmentKey {
    static let defaultValue: (any MediaRepositoryProtocol)? = nil
}

extension EnvironmentValues {
    var diMediaRepository: (any MediaRepositoryProtocol)? {
        get { self[DIMediaRepositoryKey.self] }
        set { self[DIMediaRepositoryKey.self] = newValue }
    }
}

// MARK: - Mini player bar

/// Compact now-playing bar overlaid above the tab bar by RootView whenever
/// something is playing. Self-contained: tapping the title area presents the
/// full `PlayerSheetView` from within this view.
struct MiniPlayerBar: View {
    private let audioPlayer: any AudioPlayerServicing
    @State private var showsFullPlayer = false
    @Environment(\.diMediaRepository) private var mediaRepository
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(audioPlayer: any AudioPlayerServicing) {
        self.audioPlayer = audioPlayer
    }

    var body: some View {
        barContent
        .sheet(isPresented: $showsFullPlayer) {
            PlayerSheetView(audioPlayer: audioPlayer, mediaRepository: mediaRepository)
                .presentationDragIndicator(.visible)
        }
    }

    /// True when the AlMurshid TV live stream is playing — drives the crimson skin.
    private var isLiveStream: Bool {
        audioPlayer.nowPlaying?.id == MediaPlayback.liveStreamID
    }

    private var accent: Color {
        isLiveStream ? DIColor.crimson : DIColor.primary
    }

    @ViewBuilder
    private var barContent: some View {
        if let nowPlaying = audioPlayer.nowPlaying {
            VStack(spacing: 0) {
                progressLine
                HStack(spacing: DISpacing.sm) {
                    artwork
                    openPlayerButton(nowPlaying)
                    controlButton(
                        systemImage: "gobackward.15",
                        label: "Back 15 seconds"
                    ) {
                        DIHaptics.light()
                        audioPlayer.skipBackward(15)
                    }
                    Button {
                        DIHaptics.soft()
                        audioPlayer.togglePlayPause()
                    } label: {
                        Image(systemName: (audioPlayer.isPlaying || audioPlayer.isBuffering) ? "pause.fill" : "play.fill")
                            .diInterfaceFont(.title3)
                            .foregroundStyle(accent)
                            .frame(width: 44, height: 44)
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    }
                    .buttonStyle(DIPressableStyle())
                    .accessibilityLabel(Text(audioPlayer.playbackError != nil ? "Retry" : (audioPlayer.isPlaying || audioPlayer.isBuffering) ? "Pause" : "Play"))
                    controlButton(
                        systemImage: "xmark",
                        label: "Stop playback"
                    ) {
                        audioPlayer.stop()
                    }
                }
                .padding(.horizontal, DISpacing.md)
                .padding(.vertical, DISpacing.sm)
            }
            .background { barBackground }
            .clipShape(RoundedRectangle(cornerRadius: DIRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DIRadius.md, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [accent.opacity(0.35), DIColor.border.opacity(0.5)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: accent.opacity(0.20), radius: 12, y: 4)
            .padding(.horizontal, DISpacing.sm)
        }
    }

    /// Frosted glass with a faint accent wash, so the bar floats over content.
    private var barBackground: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            LinearGradient(
                colors: [accent.opacity(0.10), Color.clear],
                startPoint: .leading, endPoint: .trailing
            )
        }
    }

    /// A small gradient medallion standing in for artwork; crimson when live.
    private var artwork: some View {
        ZStack {
            Circle().fill(isLiveStream ? MediaStyle.crimson : DIGradient.emerald)
            Image(systemName: isLiveStream ? "dot.radiowaves.left.and.right" : "waveform")
                .diInterfaceFont(.subheadline, weight: .semibold)
                .foregroundStyle(.white)
        }
        .frame(width: 34, height: 34)
        .shadow(color: accent.opacity(0.35), radius: 5, y: 2)
        .accessibilityHidden(true)
    }

    private func openPlayerButton(_ nowPlaying: AudioPlayableItem) -> some View {
        Button {
            showsFullPlayer = true
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(nowPlaying.title)
                    .diInterfaceFont(.subheadline, weight: .semibold)
                    .foregroundStyle(DIColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if audioPlayer.playbackError != nil {
                    Text("Audio unavailable · Tap play to retry").diInterfaceFont(.caption).foregroundStyle(DIColor.textMuted)
                } else if audioPlayer.isBuffering {
                    Text("Buffering…").diInterfaceFont(.caption).foregroundStyle(DIColor.textMuted)
                } else if isLiveStream {
                    MediaLivePill()
                } else {
                    // The time played and the whole length come first, so a
                    // long name never pushes them off the bar.
                    HStack(spacing: 4) {
                        Text(verbatim: timeText)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(DIColor.textPrimary.opacity(0.85))
                            .fixedSize()
                            .accessibilityIdentifier("mini-player-time")
                        if let subtitle = nowPlaying.subtitle {
                            Text(verbatim: "· \(subtitle)")
                                .diInterfaceFont(.caption2)
                                .foregroundStyle(DIColor.textMuted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Now playing: \(nowPlaying.title)"))
        .accessibilityValue(Text(verbatim: isLiveStream ? "" : timeText))
        .accessibilityHint(Text("Opens the full player"))
    }

    private func controlButton(
        systemImage: String,
        label: LocalizedStringKey,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .diInterfaceFont(.subheadline, weight: .semibold)
                .foregroundStyle(DIColor.textPrimary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    /// Thin elapsed-fraction line along the top edge of the bar. Fills from
    /// the leading edge, so it mirrors correctly under right-to-left layout.
    private var progressLine: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(DIColor.border.opacity(0.5))
                Capsule()
                    .fill(isLiveStream ? MediaStyle.crimson : DIGradient.goldSheen)
                    .frame(width: max(0, proxy.size.width * progressFraction))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 2.5)
        .accessibilityHidden(true)
    }

    private var timeText: String {
        MediaTimeFormat.elapsedOfTotal(audioPlayer.currentTime, audioPlayer.duration)
    }

    private var progressFraction: CGFloat {
        let duration = audioPlayer.duration
        guard duration.isFinite, duration > 0 else { return 0 }
        let fraction = audioPlayer.currentTime / duration
        guard fraction.isFinite else { return 0 }
        return CGFloat(min(1, max(0, fraction)))
    }
}
