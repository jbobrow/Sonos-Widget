import SwiftUI

/// Staged content for App Store screenshots, so they can be retaken without any speakers.
///
/// Debug builds only. Launch with `-screenshotDemo remote` or `-screenshotDemo about` to open
/// that page with a made-up household, and add `-introPage <0-4>` to open the walkthrough on
/// a given page. While either is set the app leaves the network alone. `Tools/screenshots.sh`
/// runs through all of them.
enum ScreenshotDemo {
    enum Scene: String {
        case remote
        case about
    }

    #if DEBUG
    static let scene: Scene? = UserDefaults.standard.string(forKey: "screenshotDemo").flatMap { Scene(rawValue: $0) }
    static let introPage: Int? = UserDefaults.standard.object(forKey: "introPage") == nil
        ? nil
        : UserDefaults.standard.integer(forKey: "introPage")
    #else
    static let scene: Scene? = nil
    static let introPage: Int? = nil
    #endif

    /// True when the app should show the made-up household and not look for real speakers.
    static var isActive: Bool { scene != nil || introPage != nil }

    /// Six rooms: two grouped and playing, one paused, three idle.
    static var snapshot: SonosSnapshot {
        WidgetContent.sample.snapshot ?? SonosSnapshot(groups: [], fetchedAt: Date())
    }

    /// The room the Remote page opens on.
    static let focusPlayerID = "sample-kitchen"
}

/// A made-up album cover for the staged Remote page: a white sun setting behind black bars.
struct DemoCover: View {
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                Color.black
                Circle()
                    .fill(Color.white)
                    .frame(width: side * 0.56, height: side * 0.56)
                // Bars across the lower half of the sun, thicker toward the bottom.
                VStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { index in
                        Color.clear
                            .frame(height: side * 0.034)
                        Color.black
                            .frame(height: side * (0.012 + 0.009 * CGFloat(index)))
                    }
                }
                .frame(width: side * 0.6)
                .offset(y: side * 0.15)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}
