import AppIntents
import WidgetKit

// The buttons in the widget run these intents. Each one sends a SOAP command straight to a
// speaker, saves the resulting state to the shared store, and asks WidgetKit to redraw.
//
// This file belongs to both the app and the widget extension. From a widget the intent runs
// inside the extension; from the previews on the About page it runs inside the app.

struct SetPlayingIntent: AppIntent {
    static let title: LocalizedStringResource = "Play or Pause Room"
    static let isDiscoverable = false

    @Parameter(title: "Room ID") var playerID: String
    @Parameter(title: "Play") var play: Bool

    init() {}

    init(playerID: String, play: Bool) {
        self.playerID = playerID
        self.play = play
    }

    func perform() async throws -> some IntentResult {
        await SonosActions.perform(.setPlaying(play), playerID: playerID)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct SkipIntent: AppIntent {
    static let title: LocalizedStringResource = "Skip Track"
    static let isDiscoverable = false

    @Parameter(title: "Room ID") var playerID: String
    @Parameter(title: "Forward") var forward: Bool

    init() {}

    init(playerID: String, forward: Bool) {
        self.playerID = playerID
        self.forward = forward
    }

    func perform() async throws -> some IntentResult {
        await SonosActions.perform(forward ? .next : .previous, playerID: playerID)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct AdjustVolumeIntent: AppIntent {
    static let title: LocalizedStringResource = "Adjust Volume"
    static let isDiscoverable = false

    @Parameter(title: "Room ID") var playerID: String
    @Parameter(title: "Change") var delta: Int
    @Parameter(title: "Whole Group") var wholeGroup: Bool

    init() {}

    init(playerID: String, delta: Int, wholeGroup: Bool) {
        self.playerID = playerID
        self.delta = delta
        self.wholeGroup = wholeGroup
    }

    func perform() async throws -> some IntentResult {
        await SonosActions.perform(.adjustVolume(delta: delta, wholeGroup: wholeGroup), playerID: playerID)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct RefreshIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Sonos Widget"
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        await SonosActions.refresh()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
