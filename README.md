<p align="center">
  <img src="boringNotch/Assets.xcassets/AppIcon.appiconset/notchito-256.png" alt="Notchito icon" width="128">
</p>

<h1 align="center">Notchito</h1>

<p align="center">Turns the MacBook notch into a file converter, a Claude Code monitor and a media hub.</p>

> [!IMPORTANT]
> **Notchito is a fork of [Boring Notch](https://github.com/TheBoredTeam/boring.notch) by [TheBoredTeam](https://github.com/TheBoredTeam).**
> Most of the app is their work, including the notch itself, media controls, calendar, mirror, HUDs and file shelf.
> This is an independent personal project, not affiliated with or endorsed by them.

## What this fork adds

Changes since December 2026, on top of upstream commit [`b7611bb`](https://github.com/TheBoredTeam/boring.notch/commit/b7611bb):

- **File conversion by drag and drop.** Drop files on a format in the notch and the result is saved beside the original, without overwriting anything.
  - Images (PNG, JPG, HEIC, WEBP, AVIF, TIFF, GIF, BMP, PSD and more) to PNG, JPG, HEIC, WEBP, TIFF, GIF, BMP or PDF.
  - PDF pages to any of those image formats, or the PDF's text to TXT.
- **Claude Code status.** The closed notch shows when a session is working, needs your approval or has finished, with optional sounds.
- **Its own identity.** New name, icon and bundle identifier. The upstream automatic updater is turned off.

### How the Claude Code integration works

[Claude Code hooks](https://code.claude.com/docs/en/hooks) send events to a small HTTP listener inside the app. It accepts connections only from this Mac (`127.0.0.1`) and requires a random token created on first launch. It only displays status and never approves anything for you.

To connect it, open **Settings > Claude**, copy the hook configuration and merge it into `~/.claude/settings.json`. That configuration contains your token, so do not publish it.

## Known limits

- Animated images convert as a single frame.
- WEBP and PDF results do not keep photo metadata such as date and camera.
- Scanned PDFs have no text to extract, and password-protected PDFs are not supported.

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

## Credits and license

- [Boring Notch](https://github.com/TheBoredTeam/boring.notch), by TheBoredTeam and its contributors, is the base of this app.
- [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) and [NotchDrop](https://github.com/Lakr233/NotchDrop) are used by the original project.
- [libwebp](https://chromium.googlesource.com/webm/libwebp), by Google, writes WEBP files.

See [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES) for the full notices.

Like the original, Notchito is licensed under the [GNU General Public License v3.0](LICENSE).
