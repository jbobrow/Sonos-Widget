import SwiftUI
import UIKit
import WidgetKit

/// The walkthrough: a short slideshow with one idea per page, in the same shape as the
/// first-launch walkthrough in Jon Bobrow's other apps (Skip at the top, illustration, title
/// and a line of text, page dots, one big button).
///
/// Shown once when the app first opens (`isWelcome`), and any time afterwards from About.
struct HowToView: View {
    @EnvironmentObject private var model: RemoteModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let isWelcome: Bool
    /// The page to open on. Only staged screenshots start anywhere but the first.
    var startPage = 0

    @State private var page = 0
    private let pageCount = 5

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if page < pageCount - 1 {
                    Button(isWelcome ? "Skip" : "Close") {
                        dismiss()
                    }
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.secondary)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 20)
                }
            }
            .frame(height: 44)

            TabView(selection: $page) {
                HowToPage(
                    title: "Sonos Widget",
                    message: "Control your Sonos speakers from the Home Screen, without opening an app."
                ) {
                    AppIconView(size: 120)
                        .shadow(color: Color.black.opacity(0.2), radius: 14, y: 6)
                }
                .tag(0)

                HowToPage(
                    title: "Add it to your Home Screen",
                    message: "Touch and hold an empty spot, tap Edit, then Add Widget, and search for Sonos Widget."
                ) {
                    HomeScreenArt()
                }
                .tag(1)

                HowToPage(
                    title: "One speaker, five buttons",
                    message: "Back, play/pause, forward, and volume down and up. Touch and hold the widget to choose its room."
                ) {
                    preview(.systemSmall, scale: 1)
                }
                .tag(2)

                HowToPage(
                    title: "More speakers",
                    message: "Medium shows two speakers and large six, or more when they're grouped. Grouped speakers share play buttons and keep their own volume."
                ) {
                    preview(.systemLarge, scale: 0.8)
                }
                .tag(3)

                HowToPage(
                    title: "Away from home",
                    message: "Off your home Wi-Fi the widget goes grey. Tap it when you're back to refresh."
                ) {
                    AwayFromHomeDemo()
                }
                .tag(4)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 7) {
                ForEach(0..<pageCount, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? Color.primary : Color.secondary.opacity(0.4))
                        .frame(width: index == page ? 20 : 7, height: 7)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: page)
            .padding(.bottom, 20)

            Button {
                if page < pageCount - 1 {
                    withAnimation { page += 1 }
                } else {
                    dismiss()
                }
            } label: {
                Text(page < pageCount - 1 ? "Continue" : (isWelcome ? "Get started" : "Done"))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.accent, in: Capsule())
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .background(pageBackground.ignoresSafeArea())
        .onAppear {
            page = min(max(startPage, 0), pageCount - 1)
        }
    }

    /// In dark mode the page is a dark grey rather than black, which gives the glass panels
    /// under the widgets something to stand out against.
    private var pageBackground: Color {
        Color(uiColor: colorScheme == .dark ? UIColor.secondarySystemGroupedBackground : UIColor.systemGroupedBackground)
    }

    /// The real widget when speakers are connected (its buttons work), otherwise sample rooms.
    private func preview(_ family: WidgetFamily, scale: CGFloat) -> some View {
        WidgetPreview(content: family == .systemSmall ? smallPreviewContent : previewContent,
                      family: family, scale: scale)
            .allowsHitTesting(model.snapshot != nil)
    }

    /// The small widget's page is about one speaker, so the sample for it is one room on its
    /// own. With real speakers it's whatever the widget would really show.
    private var smallPreviewContent: WidgetContent {
        model.snapshot == nil || ScreenshotDemo.isActive ? .sampleSolo : previewContent
    }

    private var previewContent: WidgetContent {
        guard let snapshot = model.snapshot, let focus = model.focusGroup else { return .sample }
        let playerID = model.selectedPlayerID.flatMap { snapshot.player($0)?.id } ?? focus.members.first?.id
        return WidgetContent(status: model.phase == .unreachable ? .unreachable : .ready,
                             snapshot: snapshot, focusPlayerID: playerID,
                             reveals: ScreenshotDemo.isActive ? [:] : SharedStore.shared.reveals,
                             volumeStep: model.volumeStep,
                             volumeReadouts: ScreenshotDemo.isActive ? [:] : SharedStore.shared.volumeReadouts,
                             playButtonsOnRight: model.playButtonsOnRight)
    }
}

/// Illustration on top, then a title and a short explanation.
private struct HowToPage<Art: View>: View {
    let title: String
    let message: String
    @ViewBuilder let art: Art

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)
            art
                .frame(maxWidth: 340)
            Spacer(minLength: 28)
            Text(title.noWidow)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
            Text(message.noWidow)
                .font(.system(size: 17, weight: .medium, design: .rounded))
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
                .padding(.top, 10)
            Spacer(minLength: 20)
        }
        .padding(.horizontal, 24)
    }
}

/// The greyed-out small widget, for the walkthrough. Touching it spins the refresh arrow
/// once, to show that a tap refreshes. Nothing is sent to the speakers from here.
private struct AwayFromHomeDemo: View {
    @State private var spins = 0

    var body: some View {
        OfflineFace(family: .systemSmall, spin: spins)
            .padding(16)
            .frame(width: 158, height: 158)   // a small widget's size on the Home Screen
            .widgetPanel(cornerRadius: 22)
            .onTapGesture {
                spins += 1
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Greyed-out widget"))
            .accessibilityHint(Text("Shows the refresh arrow turning"))
            .accessibilityAddTraits(.isButton)
    }
}

/// A corner of a Home Screen: app icons in grey, with the widget in the place of four.
private struct HomeScreenArt: View {
    private let icon: CGFloat = 58
    private let gap: CGFloat = 16

    var body: some View {
        let widget = icon * 2 + gap
        VStack(spacing: gap) {
            HStack(spacing: gap) {
                SpeakerGlyph(height: 62, color: Color.primary)
                    .frame(width: widget, height: widget)
                    .widgetPanel(cornerRadius: 26)
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        appIcon
                        appIcon
                    }
                    HStack(spacing: gap) {
                        appIcon
                        appIcon
                    }
                }
            }
            HStack(spacing: gap) {
                appIcon
                appIcon
                appIcon
                appIcon
            }
        }
        .accessibilityHidden(true)
    }

    private var appIcon: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.primary.opacity(0.1))
            .frame(width: icon, height: icon)
    }
}

private extension String {
    /// Joins the last two words with a non-breaking space so a line never ends
    /// with a single word on its own.
    var noWidow: String {
        guard let space = range(of: " ", options: .backwards) else { return self }
        return replacingCharacters(in: space, with: "\u{00A0}")
    }
}
