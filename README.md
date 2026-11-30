# Sonos Widget

An iPhone Home Screen widget that shows what your Sonos system is playing and controls it,
without opening an app. It talks straight to the speakers over your Wi-Fi using the local
SOAP/UPnP API on port 1400, so there is no cloud round trip and no Sonos account.

The direct-to-speaker idea comes from Aaron Zinman's
[Magic Remote](https://www.azinman.com/projects/sonos-replacement.html).

## What you get

On a widget each speaker is a pill: its name, volume down, ten boxes showing the level, and
volume up. For a moment after a volume tap the level also shows as a number. Back,
play/pause and forward appear once per group, because grouped speakers always play the same
thing.

| Widget | Speakers shown |
| --- | --- |
| Small | Its own group: 2 speakers, or this room and one pill for the whole group |
| Medium | 2 speakers, or one group of up to 4 |
| Large | 7 lines: a group's play buttons take one, each speaker one (two across when short of room) |

Each medium and large widget chooses which side its play buttons sit on: touch and hold the
widget, tap Edit Widget, and pick Left or Right.

The widgets don't try to follow the music, and never show artwork: iOS only refreshes a
widget every 15 minutes or so, so that would usually be out of date. Beside the play buttons
a widget shows a station or source label ("Jazz FM", "Spotify", "TV") when there is one. It
names the track only when that is known to be right:

- for about 15 seconds after you press play, forward or back (less if the track is about to
  end), and only once the speaker confirms a skip has taken effect. A widget can't scroll
  text, so the one line shows the title for the first half and the artist for the second;
- for as long as a queue is paused, because play will resume that same track. This shows
  the title only.

The app shows the track and its artwork all the time, since it is live while open.

The app has two pages:

- **Remote** is the full-size version: now playing and transport controls on top, then one
  row per room with a volume slider and mute. The circle at the start of a row adds that room
  to what's playing (or takes it out), so sending the current music to another speaker is
  one tap.
- **About** is a short menu: *How to use* (a five-page walkthrough with live, working widget
  previews), *How it works*, *Speakers* (search, add by IP address), and the widget volume
  step. The walkthrough also appears once on first launch.

The whole app and the widgets are black and white, following light and dark mode.

Each widget can be told which room to show first (touch and hold → Edit Widget). Left empty,
it starts with the room you used in the last 30 minutes, otherwise whatever is playing, and
fills the remaining rows with the rooms grouped with it, then the rest.

## Build and run

Requires Xcode 15 or later and an iPhone on iOS 17 or later.

1. Open `SonosWidget.xcodeproj`.
2. Select the **SonosWidget** target → Signing & Capabilities → choose your team. Do the same
   for **SonosWidgetExtension**.
3. If the bundle ID `com.jonbobrow.SonosWidget` or the App Group `group.com.jonbobrow.SonosWidget`
   isn't yours to use, change them in both targets. The App Group string also lives in
   `Shared/Core/SharedStore.swift` (`appGroupID`) and in the two `.entitlements` files; all
   of them must match.
4. Run on your iPhone while it's on the same Wi-Fi as the speakers. Allow **Local Network**
   access when asked. The app finds the speakers by Bonjour.
5. Add the widget from the Home Screen (the About page has the steps).

`./Tools/build.sh` compiles both targets for the simulator from the command line.

## How it works

```
App ──┐                       ┌── ZoneGroupTopology  (which rooms, which groups)
      ├── SOAP over HTTP ───► │   AVTransport        (play, pause, skip, track info, grouping)
Widget┘   speaker-ip:1400     └── RenderingControl   (volume, mute)
   │
   └── App Group: speaker addresses + last snapshot, shared between app and widget
```

- `Shared/Core` is plain Foundation: SOAP envelopes, XML parsing, the client, and the shared
  store. It has no UI dependencies and is unit-tested (`swift test`, no simulator needed)
  against a fake household that answers like real speakers.
- `Shared/Intents.swift` holds the App Intents behind the widget's buttons. Each intent
  sends one command to a speaker, saves the new state, and asks WidgetKit to redraw.
- `Shared/WidgetViews.swift` is the widget UI. It is shared with the app so the About page
  renders the exact same views.
- `Widget/` is the WidgetKit extension: timeline provider and the room picker.
- `App/` is the app: Bonjour discovery, a two-second poll while open, and the two pages.

## Good to know

- **Home Wi-Fi only.** When the speakers can't be reached the widget drops its buttons and
  shows the app's speaker mark in grey, with a small refresh arrow in the corner. It wakes
  when you tap anywhere on it, on its next automatic refresh, or when the app is opened.
- **Widgets aren't live.** iOS refreshes a widget roughly every 15 minutes at best, which is
  why they carry buttons and not track info. A widget updates right after any button tap and
  whenever the app is opened. A tap always does what the button showed (the play button
  sends Play, never "toggle"), so a stale widget can't do the opposite of what you meant.
- **Volume moves in steps** on the widget because widgets can't hold sliders. The step is
  adjustable on the About page (default 4).
- **Speaker addresses** are remembered. If your router hands out new ones, open the app and
  it will find them again; the widget can't run discovery itself.
- Next/previous are ignored by sources that can't skip (most radio). TV and line-in hide them.

## Website and App Store listing

- `docs/` is the website, served by GitHub Pages at [sonos.jonbobrow.com](https://sonos.jonbobrow.com):
  a teaser page with a working copy of the widget, plus the privacy policy and support
  page the App Store asks for. It has no build step. On the teaser, white speakers drop
  onto a seamless floor with real physics (`scene.js`), a − / + adds them or pops them
  (a squash, a swell, then a burst of small white, grey and black pieces), and the widget
  grows to fit (`main.js`). The speakers are one group: one set of play buttons,
  a volume pill each, and the same public-domain Bach from all of them, read from the
  Internet Archive. Once the music is audible the rings on the
  floor go out on its notes (`beat.js` listens for each one starting). Browsers keep a page silent until it's pressed, so a speaker button in
  the corner shows sound as off until then, and mutes after. The small sounds
  (a knock when a speaker lands or tips over, a soft boom for the pop, a faint note as each
  piece vanishes) are made on the spot with Web Audio. The 3D and physics code is
  three.js and cannon-es, bundled into `docs/vendor/libs.js` by `Tools/build_site_libs.sh`;
  rerun that only when `scene.js` needs something new from them.
- `AppStore/` holds the listing text and screenshots. `./Tools/screenshots.sh` retakes the
  screenshots on the simulator using made-up speakers, so no Sonos system is needed.

## Regenerating the project

The Xcode project is generated by `Tools/generate_project.rb` (needs `gem install xcodeproj`).
Run it after adding or removing source files outside Xcode. Files in `Shared/` go to both
targets, `App/` to the app, `Widget/` to the extension.

Sonos Widget is an independent project and is not affiliated with Sonos, Inc.
