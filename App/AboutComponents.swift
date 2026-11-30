import SwiftUI
import UIKit
import WidgetKit

// Small pieces shared by the About pages and the walkthrough.

/// The app icon, drawn in code so it stays sharp at any size: a white speaker on black.
struct AppIconView: View {
    var size: CGFloat = 88

    var body: some View {
        let corner = size * 0.225
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.black)
            // In the icon's artwork the speaker is 600 tall on a 1024 canvas.
            SpeakerGlyph(height: size * 600 / 1024, color: Color.white)
        }
        .frame(width: size, height: size)
        // A hairline keeps the black tile visible against a black background in dark mode.
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// A filled capsule button in the app's black and white style.
struct ProminentButtonStyle: ButtonStyle {
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, 18)
            .padding(.vertical, fullWidth ? 14 : 9)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
    }
}

/// A rounded panel on the grouped background.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// An icon with a short title and explanation.
struct Fact: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(Color.primary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A widget drawn at its Home Screen size, inside the app. `scale` shrinks it to fit.
struct WidgetPreview: View {
    let content: WidgetContent
    let family: WidgetFamily
    var scale: CGFloat = 1

    private var size: CGSize {
        switch family {
        case .systemSmall: return CGSize(width: 158, height: 158)
        case .systemMedium: return CGSize(width: 338, height: 158)
        default: return CGSize(width: 338, height: 354)
        }
    }

    var body: some View {
        SonosWidgetView(content: content, family: family)
            // Inside the app nothing ever "refreshes" these, so they shouldn't look as if
            // they're waiting to.
            .environment(\.widgetDimsWhileUpdating, false)
            .padding(16)
            .frame(width: size.width, height: size.height)
            .widgetPanel(cornerRadius: 22)
            .scaleEffect(scale)
            .frame(width: size.width * scale, height: size.height * scale)
    }
}

extension View {
    /// The panel a widget preview sits on: Liquid Glass where the system has it, which sets
    /// the widget apart from the page in light and dark mode alike. Earlier systems get a
    /// plain panel with a soft shadow.
    @ViewBuilder
    func widgetPanel(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(Color(uiColor: .systemBackground), in: shape)
                .shadow(color: Color.black.opacity(0.12), radius: 10, y: 4)
        }
    }
}
