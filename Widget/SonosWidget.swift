import AppIntents
import SwiftUI
import UIKit
import WidgetKit

@main
struct SonosWidgetBundle: WidgetBundle {
    var body: some Widget {
        SonosRemoteWidget()
    }
}

struct SonosRemoteWidget: Widget {
    let kind = "SonosRemoteWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectRoomIntent.self, provider: SonosTimelineProvider()) { entry in
            SonosWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Sonos")
        .description("Play, pause, skip and change volume on your speakers without opening an app.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct SonosWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SonosEntry

    var body: some View {
        SonosWidgetView(content: entry.content, family: family)
            .containerBackground(for: .widget) {
                Color(uiColor: .systemBackground)
            }
            // Tapping anywhere that isn't a button opens the app on this room.
            .widgetURL(entry.content.deepLink)
    }
}

// MARK: - Timeline

struct SonosEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent
}

struct SonosTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SonosEntry {
        SonosEntry(date: Date(), content: Self.sample(for: context.family))
    }

    /// Made-up rooms for the widget gallery: one speaker for the small widget, the whole
    /// household for the others.
    private static func sample(for family: WidgetFamily) -> WidgetContent {
        family == .systemSmall ? .sampleSolo : .sample
    }

    func snapshot(for configuration: SelectRoomIntent, in context: Context) async -> SonosEntry {
        // The widget gallery gets sample data so it appears instantly.
        if context.isPreview {
            return SonosEntry(date: Date(), content: Self.sample(for: context.family))
        }
        return SonosEntry(date: Date(), content: await Self.load(configuration))
    }

    /// The current state, arranged the way this widget's settings ask.
    private static func load(_ configuration: SelectRoomIntent) async -> WidgetContent {
        var content = await WidgetContent.load(preferredPlayerID: configuration.room?.id)
        content.playButtonsOnRight = configuration.playButtons == .right
        return content
    }

    func timeline(for configuration: SelectRoomIntent, in context: Context) async -> Timeline<SonosEntry> {
        let now = Date()
        var content = await Self.load(configuration)
        content.asOf = now
        var entries = [SonosEntry(date: now, content: content)]
        // After a play, forward or back tap the widget names the track for a few seconds:
        // the title, then the artist, then nothing. After a volume tap it shows the level
        // as a number for a moment. Each later entry is the same picture at the next of
        // those moments; iOS swaps to it on its own, without another refresh.
        for moment in content.scheduledChanges {
            var later = content
            later.asOf = moment
            entries.append(SonosEntry(date: moment, content: later))
        }
        // iOS decides how often a widget may really refresh (roughly every 15 minutes at
        // best). Any button tap, and every visit to the app, refreshes it immediately.
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

// MARK: - Widget settings ("Edit Widget")

struct SelectRoomIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Widget Settings"
    static let description: IntentDescription? = IntentDescription("Pick the room to show first, or leave it empty to start with the room you used last. On the medium and large widgets, choose which side the play buttons sit on.")

    @Parameter(title: "Room")
    var room: RoomEntity?

    /// Each widget keeps its own choice, so one can be set up for either hand.
    @Parameter(title: "Play Buttons", default: .left)
    var playButtons: PlayButtonSide

    // A small widget's play buttons span its full width, so the choice isn't offered there.
    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemSmall) {
            Summary {
                \.$room
            }
        } otherwise: {
            Summary {
                \.$room
                \.$playButtons
            }
        }
    }

    init() {}
}

/// Which side back, play and forward sit on in the medium and large widgets.
enum PlayButtonSide: String, AppEnum {
    case left
    case right

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Play Buttons"
    static let caseDisplayRepresentations: [PlayButtonSide: DisplayRepresentation] = [
        .left: "Left",
        .right: "Right",
    ]
}

struct RoomEntity: AppEntity {
    let id: String
    let name: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Room"
    static let defaultQuery = RoomQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct RoomQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [RoomEntity] {
        let known = rooms()
        // Keep a chosen room even if the speakers can't be listed right now.
        return identifiers.map { id in
            known.first { $0.id == id } ?? RoomEntity(id: id, name: "Room")
        }
    }

    func suggestedEntities() async throws -> [RoomEntity] {
        rooms()
    }

    private func rooms() -> [RoomEntity] {
        (SharedStore.shared.snapshot?.players ?? [])
            .map { RoomEntity(id: $0.id, name: $0.name) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
