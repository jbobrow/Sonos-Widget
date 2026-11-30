import SwiftUI

@main
struct SonosWidgetApp: App {
    @StateObject private var model = RemoteModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(Theme.accent)
        }
    }
}

/// Two pages: the full remote, and how to use it as a widget.
struct RootView: View {
    @EnvironmentObject private var model: RemoteModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var page: Page = ScreenshotDemo.scene == .about ? .about : .remote
    /// False until the welcome screen has been seen once.
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false

    /// The "How to use" walkthrough doubles as the first-launch welcome.
    private var showsWelcome: Binding<Bool> {
        Binding(get: {
                    // Staged screenshots open the walkthrough only when asked for a page of it.
                    ScreenshotDemo.isActive ? ScreenshotDemo.introPage != nil : !hasSeenWelcome
                },
                set: { isShown in
                    if !isShown, !ScreenshotDemo.isActive { hasSeenWelcome = true }
                })
    }

    private enum Page {
        case remote
        case about
    }

    var body: some View {
        TabView(selection: $page) {
            RemoteView()
                .tabItem { Label("Remote", systemImage: "hifispeaker.2.fill") }
                .tag(Page.remote)
            AboutView()
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(Page.about)
        }
        .onAppear { model.start() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.start()
            case .background: model.stop()
            default: break
            }
        }
        .fullScreenCover(isPresented: showsWelcome) {
            HowToView(isWelcome: true, startPage: ScreenshotDemo.introPage ?? 0)
                .environmentObject(model)
        }
        .onOpenURL { url in
            // A tap on the widget lands here with that widget's room.
            model.handle(url: url)
            page = .remote
        }
    }
}
