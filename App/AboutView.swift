import SwiftUI
import UIKit

/// The app icon, a short menu where each item opens its own page, and at the bottom a
/// small credit and "Apps by Jon Bobrow" in his hand, as on the About page of his other apps.
struct AboutView: View {
    @EnvironmentObject private var model: RemoteModel
    @State private var showsHowTo = false

    /// Every app links here.
    private static var moreApps: URL { URL(string: "https://app.jonbobrow.com")! }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    AppIconView(size: 88)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
                }

                Section {
                    // The walkthrough is a slideshow, so it opens over the page.
                    Button {
                        showsHowTo = true
                    } label: {
                        AboutRow(symbol: "square.grid.2x2.fill", title: "How to use",
                                 detail: "A quick walkthrough")
                    }
                    NavigationLink {
                        HowItWorksView()
                    } label: {
                        AboutRow(symbol: "bolt.fill", title: "How it works",
                                 detail: "Straight to your speakers, no cloud")
                    }
                    NavigationLink {
                        SpeakersView()
                    } label: {
                        AboutRow(symbol: "hifispeaker.2.fill", title: "Speakers", detail: speakersSummary)
                    }
                }

                Section {
                    Picker("Volume step", selection: $model.volumeStep) {
                        ForEach([1, 2, 4, 5, 10], id: \.self) { step in
                            Text("\(step)").tag(step)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Widget volume step")
                } footer: {
                    Text("How far one tap of the widget's − or + moves the volume.")
                }

                Section {
                    Picker("Play buttons", selection: $model.playButtonsOnRight) {
                        Text("Left").tag(false)
                        Text("Right").tag(true)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Widget play buttons")
                } footer: {
                    Text("The side back, play and forward sit on in the medium and large widgets.")
                }

                Section {
                    VStack(spacing: 12) {
                        // Small print, with the link inline rather than as a row of its own.
                        Text("Inspired by [Aaron Zinman's Magic Remote](https://www.azinman.com/projects/sonos-replacement.html). Not affiliated with Sonos, Inc.")
                            .font(.footnote)
                            .foregroundStyle(Color.secondary)
                            .multilineTextAlignment(.center)
                        Link(destination: Self.moreApps) {
                            SignatureLabel(signature: .appsBy, mark: .linkOut)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.primary)   // the signature takes its gray from this
                        .accessibilityHint("Opens app.jonbobrow.com")
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }
            // No title bar here; the pages this menu opens bring their own.
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showsHowTo) {
                HowToView(isWelcome: false)
                    .environmentObject(model)
            }
        }
    }

    private var speakersSummary: String {
        guard let count = model.snapshot?.players.count else { return "None found yet" }
        return count == 1 ? "1 room connected" : "\(count) rooms connected"
    }
}

private struct AboutRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(Theme.onAccent)
                .frame(width: 32, height: 32)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - How it works

struct HowItWorksView: View {
    var body: some View {
        ScrollView {
            Card {
                VStack(alignment: .leading, spacing: 16) {
                    Fact(symbol: "bolt.fill", title: "Direct to the speaker",
                         detail: "Every tap is one small message sent straight to a speaker over your Wi-Fi, using the local control API every Sonos speaker has. No cloud and no Sonos account, which is why it's quick.")
                    Fact(symbol: "house.fill", title: "Home Wi-Fi only",
                         detail: "It works while your iPhone is on the same network as the speakers, even if the internet is down. Away from home the widget turns into a grey speaker; tap it once you're back to wake it.")
                    Fact(symbol: "clock.arrow.circlepath", title: "Buttons, not a display",
                         detail: "iOS only lets a widget refresh every 15 minutes or so, so the widget doesn't try to follow the music. After you press play, forward or back it shows the title and then the artist, for about 15 seconds in all, and while paused it shows the title of what will resume. Otherwise it shows a station or source label when there is one.")
                    Fact(symbol: "speaker.wave.2.fill", title: "Volume",
                         detail: "Widgets can't hold sliders, so volume there moves in steps. Use the sliders on the Remote page for fine control, and to see what's playing.")
                    Fact(symbol: "plus.circle", title: "More rooms",
                         detail: "On the Remote page, tap the circle beside a room to play the current music there too. Tap it again to take that room out.")
                }
            }
            .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("How it works")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Speakers

struct SpeakersView: View {
    @EnvironmentObject private var model: RemoteModel
    @State private var manualHost = ""
    @State private var manualMessage: String?
    @State private var isAdding = false
    @State private var isSearching = false

    var body: some View {
        List {
            Section {
                if let snapshot = model.snapshot {
                    ForEach(snapshot.players.sorted { $0.name < $1.name }) { player in
                        HStack {
                            Text(player.name)
                            Spacer()
                            Text(player.host)
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Color.secondary)
                        }
                    }
                } else {
                    Text(model.phase == .searching ? "Looking for speakers…" : "No speakers found yet.")
                        .foregroundStyle(Color.secondary)
                }
            } header: {
                Text("Rooms")
            }

            Section {
                Button(isSearching ? "Searching…" : "Search Again") {
                    isSearching = true
                    Task { @MainActor in
                        await model.rescan()
                        isSearching = false
                    }
                }
                .disabled(isSearching)
                if model.snapshot != nil {
                    Button("Forget These Speakers", role: .destructive) {
                        model.forgetSpeakers()
                    }
                }
            }

            Section {
                HStack {
                    TextField("192.168.1.20", text: $manualHost)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(isAdding ? "Adding…" : "Add") {
                        addManualHost()
                    }
                    .buttonStyle(.borderless)
                    .disabled(isAdding || manualHost.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let manualMessage {
                    Text(manualMessage)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
            } header: {
                Text("Add by IP address")
            } footer: {
                Text("Only needed if searching finds nothing. One speaker is enough; it knows about the rest.")
            }
        }
        .navigationTitle("Speakers")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func addManualHost() {
        let host = manualHost
        isAdding = true
        manualMessage = nil
        Task { @MainActor in
            let added = await model.addSpeaker(host: host)
            isAdding = false
            manualMessage = added ? "Connected." : "No Sonos speaker answered at that address."
            if added { manualHost = "" }
        }
    }
}
