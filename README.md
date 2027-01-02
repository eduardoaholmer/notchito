<p align="center">
  <img src="boringNotch/Assets.xcassets/AppIcon.appiconset/notchito-256.png" alt="Notchito icon" width="128">
</p>

<h1 align="center">Notchito</h1>

<p align="center">Turns the MacBook notch into a file toolbox, a Claude Code companion, a study timer and a media hub.</p>

<p align="center"><b>English</b> · <a href="README.pt-BR.md">Português</a></p>

> [!IMPORTANT]
> **Notchito is a fork of [Boring Notch](https://github.com/TheBoredTeam/boring.notch) by [TheBoredTeam](https://github.com/TheBoredTeam).**
> Most of the app is their work, including the notch itself, media controls, calendar, mirror, HUDs and file shelf.
> This is an independent personal project, not affiliated with or endorsed by them.

## What this fork adds

Changes since December 2026, on top of upstream commit [`b7611bb`](https://github.com/TheBoredTeam/boring.notch/commit/b7611bb):

- **File conversion by drag and drop.** Drop files on a format in the notch and the result is saved beside the original, without overwriting anything.
  - Images (PNG, JPG, HEIC, WEBP, AVIF, TIFF, GIF, BMP, PSD and more) to PNG, JPG, HEIC, WEBP, TIFF, GIF, BMP or PDF.
  - PDF pages to any of those image formats, or the text of a PDF or image to TXT.
- **File tools.** Compress an image, crop it to 1080×1350 or 1080×1920, remove its background, join PDFs and images in one PDF, or copy the text in a picture or scanned PDF. Everything runs on the Mac.
- **Claude Code status.** The closed notch shows when a session is working, needs your approval or has finished, with optional sounds. It follows sessions in Herdr, in a terminal or editor and in the Claude app. Click the notice to go there.
- **Caps Lock light.** The light of the built-in keyboard gives two quick blinks when Claude needs you and one short blink for a finished turn you have not seen.
- **Approve from the notch.** A permission request shows the whole command, with buttons to allow it, deny it or answer in the terminal.
- **Study timer.** Focus and break countdown in the closed notch.
- **Keep awake.** Stops the Mac from sleeping on its own for a set time or until you turn it off, with or without the screen on. Closing the lid still puts it to sleep.
- **System monitor.** A tab with processor, memory, network and battery, plus the battery of Bluetooth accessories that report it. Click the processor or the memory to see how much each program uses and to quit one. It only takes readings while it is open.
- **Color picker.** Pick a color from anywhere on the screen and its HEX code is copied.
- **A volume for each app.** Turn down or mute one app without changing the others. Needs macOS 14.4 and the System Audio Recording permission, which is how macOS lets an app do this. Nothing is saved or sent.
- **Microphone and sound output.** Mute every microphone from the notch or with a shortcut you choose, and pick where the sound plays. The closed notch shows when the microphone is muted, and warns you if the one in use can't be, such as an iPhone.
- **Clipboard history.** Off by default, kept in memory only, and skips password managers.
- **An island that changes size.** Each page opens at its own size. ⌥⌘M opens music and ⌥⌘G opens the grid of sections, which shows the letter for each one. Shortcuts can be changed in **Settings > Shortcuts**.
- **Start page.** Small cards such as clock, weather, music, next events, tasks and apps, in profiles you arrange yourself. A profile can change by the hour or with a Focus.
- **Agenda and tasks.** The calendars and reminders of the Mac, with a month, a day line, search, a warning before each event and a button to join the call.
- **Weather.** Forecast by Open-Meteo under a drawn sky, for a city you type or for where you are. Only an approximate place is sent.
- **Screen time and wellbeing.** Time per app, breaks, water, breathing and stretching. Off until you start them, and the numbers stay on the Mac.
- **Apple Health.** A small iPhone app, in `NotchitoPhone`, sends your activity rings, steps, water, sleep, resting heart rate and workouts to the Wellbeing page. Water logged on one shows on the other. You pair them with a code; they talk only on the local network, encrypted, with no account and no server.
- **Translation.** On the Mac with Apple's languages (macOS 15 or later), or through a server you choose, such as Ollama or OpenAI.
- **Code.** Reviews, builds and issues from GitHub, GitLab, Bitbucket and Jira, with tokens of your own kept in the keychain.
- **Windows of their own.** Agenda, tasks, notes, translation and lyrics can leave the notch and stay in a glass window.
- **Tool hub.** More than 70 tools adapted from Vorssaint, almost all of them off until you switch them on. A tool that is off is not loaded, and permissions are only requested when you switch on something that needs them.
  - Windows and Dock: window switcher, edge snapping, Dock previews, fixed Space order and protection against an accidental ⌘Q.
  - Mouse and keyboard: scrolling, buttons, gestures, text snippets and a super key.
  - Files and search: command bar, quick panel, radial menu, clean links, DMG installer and "New File" in the Finder.
  - Capture and media: annotated screenshots, text and QR codes from the screen, recording with an editor and media conversion.
  - Maintenance: cleaner, uninstaller, app updates, Homebrew, ports, monitor brightness and system alerts.
  - Island: notifications, downloads, lyrics, music queue, notes and other AI agents.
- **Menu bar panel.** Click the icon for the readings and buttons of the tools that are on.
- **Its own identity.** New name, icon and bundle identifier. The upstream automatic updater is turned off.

### How the Claude Code integration works

Claude Code keeps one small file for each open session in `~/.claude/sessions`, with its state and no conversation. The app only reads them, so the status and the light need no setup. That format is not documented: a future Claude Code could change it. In the Claude app, only Code sessions have such a file.

Answering permission requests from the notch does need setup. [Claude Code hooks](https://code.claude.com/docs/en/hooks) send events to a small HTTP listener inside the app. It accepts connections only from this Mac (`127.0.0.1`) and requires a random token created on first launch.

For a permission request, the hook waits up to a minute for a click in the notch. Without one, or if the app is closed, Claude Code asks in the terminal as usual. Requests too long to be shown in full can't be allowed from the notch, and hidden characters are made visible.

To set that up, open **Settings > Claude**, copy the hook configuration and merge it into `~/.claude/settings.json`. That configuration contains your token, so do not publish it.

## Known limits

- Animated images convert as a single frame.
- WEBP and PDF results do not keep photo metadata such as date and camera.
- Password-protected PDFs are not supported.
- The clipboard history can't recognize a password copied from a web page.
- The volume of Zoom, Teams, Discord and music production apps can't be changed, so that screen sharing and audio timing keep working in them.
- Muting works on the controls of the microphone. Siri and some call apps can work around them, so check in the call that you are muted.
- Two apps that change the volume of the same app, such as Notchito and Vorssaint, make its sound play twice.
- The same goes for the other tools: if Vorssaint and Notchito use the same key or gesture, both respond. Switch the tool off in one of them.
- Vorssaint's temporary capture links and fan control were not brought over.
- Going to the terminal brings the app to the front, not the exact window or tab.

## Building

Requires macOS 14 or later to run, and a recent version of Xcode to build.

1. Clone this repository.
2. Open `boringNotch.xcodeproj` and run the `boringNotch` scheme.

The project and source folders keep their original names so that upstream changes can still be merged.

Without an Apple developer certificate, a Release build must have Hardened Runtime turned off to launch:

```bash
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release \
  CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO build
```

### The iPhone app

1. Create `NotchitoPhone/Team.xcconfig` with the line `DEVELOPMENT_TEAM = ` and your Apple team. A free account works, but iOS then asks you to install the app again every 7 days.
2. Open `NotchitoPhone/NotchitoPhone.xcodeproj`, choose your iPhone and press Run. It needs iOS 17 or later.
3. On the Mac, open Settings → Panels → Pair an iPhone, and read the code with the iPhone.

## Credits and license

- [Boring Notch](https://github.com/TheBoredTeam/boring.notch), by TheBoredTeam and its contributors, is the base of this app.
- [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) and [NotchDrop](https://github.com/Lakr233/NotchDrop) are used by the original project.
- [libwebp](https://chromium.googlesource.com/webm/libwebp), by Google, writes WEBP files.
- [Vorssaint](https://github.com/vorssaint/vorssaint-utils), licensed under GPL-3.0-or-later, is where the `Toolkit` and `FinderNewFile` folders and part of the audio code for the volume of each app come from. Notchito is not affiliated with it.
- [cgif](https://github.com/dloebl/cgif) writes the GIFs, and the blank documents of "New File" come from [MenuWish](https://github.com/Goonwb/MenuWish).

See [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES) for the full notices.

Like the original, Notchito is licensed under the [GNU General Public License v3.0](LICENSE).
