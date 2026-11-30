# App Store listing

Everything App Store Connect asks for on the iPhone version page. Character counts are checked
against App Store Connect's limits.

## Screenshots

Apple's current iPhone size is **6.9"**, and it's the only iPhone size you must upload: App Store
Connect scales it down for the smaller sizes. Files are **1320 × 2868** px portrait
(iPhone 17 Pro Max / 18 Pro Max), PNG, with no alpha channel.

Take them with one command, from the repository root:

```
./Tools/screenshots.sh
```

It builds Debug, installs it on the iPhone 18 Pro Max simulator, sets the status bar to 9:41
with full signal, and saves each screen to `screenshots/iPhone 6.9 plain/`. Pass another
simulator's name as the first argument to use a different one.

The speakers and music in them are made up, so no Sonos system is needed. The script launches
the app with `-screenshotDemo remote|about` and `-introPage <0-4>` (see `App/ScreenshotDemo.swift`):

1. `1-remote`: the Remote page, with music playing in two grouped rooms
2. `2-one-speaker`: the walkthrough's small widget
3. `3-more-speakers`: the walkthrough's large widget, six speakers
4. `4-add-widget`: the walkthrough's Home Screen page
5. `5-away`: the greyed-out widget
6. `6-about`: the About page
7. `7-remote-dark`, `8-more-speakers-dark`: the first and third again in dark mode

A screenshot of the widgets on a real Home Screen can't be scripted: add the widgets by hand on
the simulator, then run `xcrun simctl io booted screenshot home.png`.

## Name (12 / 30)

```
Sonos Widget
```

Apple often rejects names that lead with another company's trademark. If that happens, the usual
accepted form is (16 / 30):

```
Widget for Sonos
```

## Subtitle (29 / 30)

```
Speaker remote on Home Screen
```

## Promotional text (147 / 170)

You can change this at any time without a new build.

```
Play, pause, skip and change volume on your Sonos speakers right from the Home Screen. It talks straight to your speakers, so every tap is instant.
```

## Keywords (96 / 100)

Comma-separated with no spaces after the commas. They leave out words already in the name and
subtitle, since those are indexed anyway.

```
speaker,remote,control,music,volume,play,pause,multiroom,home screen,audio,wifi,controller,sound
```

## Description (1727 / 4000)

In `description.txt`, ready to paste.

## Other fields

- **Primary category:** Music. **Secondary:** Utilities.
- **Age rating:** 4+.
- **App Privacy:** Data Not Collected. The app talks only to the speakers on the user's own
  network; nothing reaches the developer or a server.
- **Review notes** (paste into App Review Information → Notes). A reviewer without Sonos
  speakers will only ever see "No speakers found", so say so up front:
  > Sonos Widget controls Sonos speakers on the same Wi-Fi network as the iPhone. It talks to
  > them directly over the local network and has no server, account or sign-in. Without a Sonos
  > speaker on the network, the app correctly shows "No speakers found" and the widget shows
  > its setup message; there is nothing to control.
  >
  > To test with a Sonos speaker:
  > 1. Put the iPhone on the same Wi-Fi as the speaker and open the app.
  > 2. Allow Local Network access when asked. The speaker appears within a few seconds.
  > 3. Add the widget: touch and hold the Home Screen, tap Edit, Add Widget, search for
  >    Sonos Widget.
  > 4. Use the widget's buttons to play, pause, skip and change volume.
  >
  > A demo video of the app and widget in use: <link>
- **Support URL:** https://jbobrow.github.io/Sonos-Widget/support/
- **Privacy Policy URL:** https://jbobrow.github.io/Sonos-Widget/privacy/
- **Marketing URL:** https://jbobrow.github.io/Sonos-Widget/

  All three are served by GitHub Pages from `docs/` on `main`.

**iPad:** none needed. The app is iPhone-only (`TARGETED_DEVICE_FAMILY = 1`).

**App icon:** nothing to upload. App Store Connect takes it from the build.
