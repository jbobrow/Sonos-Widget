import SwiftUI
import UIKit

/// The fullscreen remote: what's playing on top, then one row per room.
///
/// Each room's name appears exactly once, in its row. The circle at the start of a row shows
/// whether that room is part of what's playing above; tapping it adds or removes the room.
struct RemoteView: View {
    @EnvironmentObject private var model: RemoteModel

    var body: some View {
        Group {
            if let snapshot = model.snapshot, let focus = model.focusGroup {
                ScrollView {
                    VStack(spacing: 28) {
                        if model.phase == .unreachable {
                            OfflineBanner()
                        }
                        NowPlayingCard(group: focus)
                        RoomList(snapshot: snapshot, focus: focus)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    // Switching rooms swaps the content in one step, with no animation.
                    .animation(nil, value: focus.id)
                }
                .refreshable { await model.refresh() }
            } else {
                ConnectView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

// MARK: - Now playing

private struct NowPlayingCard: View {
    @EnvironmentObject private var model: RemoteModel
    let group: SonosGroup

    /// One layout whether or not anything is playing, so the page keeps its shape when the
    /// music stops or when switching to a silent room. With nothing playing, the cover is a
    /// plain placeholder and the skip buttons are dimmed.
    var body: some View {
        let track = group.nowPlaying
        let canSkip = track?.canSkip ?? false
        VStack(spacing: 18) {
            RemoteArtwork(url: track?.artworkURL)
                .frame(maxWidth: 300)

            VStack(spacing: 4) {
                Text(track?.title ?? "Nothing playing")
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                // Always one line here, so the buttons below never shift.
                Text(subtitle(for: track))
                    .font(.body)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            HStack(spacing: 32) {
                TransportButton(symbol: "backward.fill", label: "Previous", size: 52) {
                    model.skip(forward: false, group: group)
                }
                .opacity(canSkip ? 1 : 0.3)
                .disabled(!canSkip)

                TransportButton(symbol: group.isPlaying ? "pause.fill" : "play.fill",
                                label: group.isPlaying ? "Pause" : "Play",
                                size: 76, prominent: true) {
                    model.setPlaying(!group.isPlaying, group: group)
                }

                TransportButton(symbol: "forward.fill", label: "Next", size: 52) {
                    model.skip(forward: true, group: group)
                }
                .opacity(canSkip ? 1 : 0.3)
                .disabled(!canSkip)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func subtitle(for track: NowPlaying?) -> String {
        guard let track else { return "Start music from Spotify or AirPlay" }
        return track.subtitle ?? " "
    }
}

private struct TransportButton: View {
    let symbol: String
    let label: String
    let size: CGFloat
    var prominent: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(prominent ? Theme.onAccent : Color.primary)
                .frame(width: size, height: size)
                .background(prominent ? Theme.accent : Theme.subtleFill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

private struct RemoteArtwork: View {
    let url: URL?
    /// The cover that has been loaded, and the address it belongs to.
    @State private var loaded: (url: URL, image: UIImage)?

    /// Only ever the cover for the current track, never a leftover from the last one.
    private var image: UIImage? {
        loaded?.url == url ? loaded?.image : nil
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Theme.placeholder)
            .overlay {
                Image(systemName: "music.note")
                    .font(.system(size: 72, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            .overlay {
                if ScreenshotDemo.isActive, url == nil {
                    // Staged screenshots have no speaker to fetch a cover from.
                    DemoCover()
                } else if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: Color.black.opacity(0.15), radius: 16, y: 8)
            .task(id: url) {
                guard let url, let image = await ArtworkCache.image(for: url, maxPixel: 900) else { return }
                loaded = (url, image)
            }
    }
}

// MARK: - Rooms

private struct RoomList: View {
    let snapshot: SonosSnapshot
    let focus: SonosGroup

    /// Every room, always in the same alphabetical order. Selecting or regrouping a room
    /// changes its circle, never its position, so rows don't jump around.
    private var rooms: [(player: SonosPlayer, group: SonosGroup)] {
        snapshot.groups
            .flatMap { group in group.members.map { (player: $0, group: group) } }
            .sorted { $0.player.name.localizedCaseInsensitiveCompare($1.player.name) == .orderedAscending }
    }

    var body: some View {
        let rooms = self.rooms
        VStack(alignment: .leading, spacing: 10) {
            if rooms.count > 1 {
                Text("Tap a circle to add or remove a room from what's playing.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 4)
            }
            VStack(spacing: 0) {
                ForEach(Array(rooms.enumerated()), id: \.element.player.id) { index, room in
                    if index > 0 {
                        Divider()
                            .padding(.leading, 56)
                    }
                    RoomRow(player: room.player, group: room.group, focus: focus)
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

/// One room: in/out of the current music, its name, and its volume.
private struct RoomRow: View {
    @EnvironmentObject private var model: RemoteModel
    let player: SonosPlayer
    let group: SonosGroup
    let focus: SonosGroup

    var body: some View {
        let inFocus = group.id == focus.id
        let muted = player.isMuted ?? false
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                membershipButton(inFocus: inFocus)

                // Tapping the name moves the now-playing card to this room.
                Button {
                    model.selectedPlayerID = player.id
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(player.name)
                            .font(.body.weight(.semibold))
                        if !inFocus, let title = group.nowPlaying?.title {
                            Text(group.isPlaying ? title : "Paused: \(title)")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                Button {
                    model.toggleMute(player)
                } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.footnote)
                        .foregroundStyle(muted ? Color.primary : Color.secondary)
                        .frame(width: 32, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(muted ? "Unmute \(player.name)" : "Mute \(player.name)"))

                Slider(value: Binding(get: { Double(player.volume ?? 0) },
                                      set: { model.setVolume(Int($0.rounded()), for: player) }),
                       in: 0...100, step: 1)
                    .accessibilityLabel(Text("\(player.name) volume"))

                Text(player.volume.map { String($0) } ?? "–")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Color.secondary)
                    .frame(width: 30, alignment: .trailing)
            }
            .disabled(player.volume == nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func membershipButton(inFocus: Bool) -> some View {
        if model.regrouping.contains(player.id) {
            ProgressView()
                .frame(width: 32, height: 32)
        } else {
            // The last room in a group can't be removed; there'd be nowhere left to play.
            let isOnlyRoom = inFocus && focus.members.count == 1
            Button {
                if inFocus {
                    model.removeFromGroup(player)
                } else {
                    model.addToGroup(player, group: focus)
                }
            } label: {
                Image(systemName: inFocus ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 26))
                    .foregroundStyle(inFocus ? Color.primary : Color.secondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(isOnlyRoom)
            .accessibilityLabel(Text(inFocus ? "Stop playing in \(player.name)" : "Also play in \(player.name)"))
        }
    }
}

// MARK: - Empty and error states

private struct OfflineBanner: View {
    var body: some View {
        Label("Can't reach your speakers. Showing the last known state.", systemImage: "wifi.slash")
            .font(.footnote)
            .foregroundStyle(Color.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct ConnectView: View {
    @EnvironmentObject private var model: RemoteModel

    var body: some View {
        if model.phase == .searching {
            ProgressView("Looking for Sonos speakers…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("No speakers found", systemImage: "hifispeaker.2")
            } description: {
                Text(model.localNetworkDenied
                     ? "Local Network access is switched off for Sonos Widget. Turn it on in Settings, then search again."
                     : "Make sure this iPhone is on the same Wi-Fi as your Sonos system. You can also add a speaker by IP address under About, Speakers.")
            } actions: {
                Button("Search Again") {
                    Task { await model.rescan() }
                }
                .buttonStyle(ProminentButtonStyle())
                if model.localNetworkDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Button("Open Settings") {
                        UIApplication.shared.open(settings)
                    }
                }
            }
        }
    }
}
