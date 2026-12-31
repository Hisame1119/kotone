<p align="center">
  <img src="assets/branding/readme_header.png" alt="Kotone — See the sound behind the lyrics. A lyrics-first YouTube Music client for iOS, Android, and Windows" width="100%">
</p>

<p align="center">
  <strong>English</strong> | <a href="README.ja.md">日本語</a>
</p>

<h1><img src="assets/branding/app_icon.png" alt="" width="40" align="absmiddle"> Kotone</h1>

**See the sound behind the lyrics.**

An unofficial, lyrics-first YouTube Music client. Lyrics light up word by word as the song plays, with translations and romanization displayed alongside.

Free · Open source · No ads · **Currently in beta**

**[Official Website](https://kotone.hisameria.com)** | **[Download](https://kotone.hisameria.com/#download)** | **[Install Guide](https://kotone.hisameria.com/guide)** | **[FAQ](https://kotone.hisameria.com/#faq)**

| Platform | Requirement |
| :--- | :--- |
| iPhone / iPad | iOS 16.0 or later |
| Android | Android 7.0 or later |
| Windows | Windows 10 / 11 (64-bit) |

> Kotone is an unofficial app developed independently and is not affiliated with YouTube or Google. Changes on YouTube's side may temporarily disrupt playback, sign-in, or lyrics.

## Features

- **Word-by-word synced lyrics** — Words light up in time with the music, with background vocals and duet parts separated cleanly.
- **Translation and romanization** — Displayed right beneath the original lyrics. The mobile app shows Japanese, English, Korean, or Chinese translations when included in the lyrics; the PC app can also fill in missing translations.
- **Multiple lyrics sources** — Searches 10 providers on mobile and 5 on PC ([full list](#lyrics-sources)).
- **Fast and fluid** — Renders lightweight ambient backgrounds from album art colors. Mobile runs up to 120 fps to match your display.
- **Offline playback** — Save tracks to your device for listening without an internet connection.
- **Background playback** — Control playback from the lock screen and Control Center on mobile.
- **Library sync** — Sign in with your YouTube Music account to access your library and liked songs.
- **Available on Windows PC** — Enjoy the same synced lyrics experience with keyboard and media key controls.

### Lyrics sources

| Edition | Providers | Sources |
| :--- | :--- | :--- |
| Mobile (iOS / Android) | 10 | Unison, AMLL TTML Database, BuaaaBot, LyricsPlus, LRCHub, LRCLIB, NetEase Cloud Music, KuGou, LiriQo, YouTube Music |
| PC (Windows) | 5 | Better Lyrics, Unison, LRCLIB, NetEase Cloud Music (off by default), YouTube Music |

You can choose which sources to use and change their priority in Settings. Some tracks may have no lyrics available or only line-synced lyrics.

## Download & Installation

Public builds are distributed on the **[Official Website](https://kotone.hisameria.com/#download)** (not available on the App Store or Google Play). You can verify file authenticity using the SHA-256 checksums listed in the download section.

| Platform | Format | How to install |
| :--- | :--- | :--- |
| iPhone / iPad | Unsigned IPA | Generally requires a PC. Connect over USB and sign with your own Apple ID. Free Apple ID signatures expire after 7 days and must be re-signed before expiry. → [Install Guide](https://kotone.hisameria.com/guide) |
| Android | APK | Download and open the APK. If prompted about unknown sources, allow your browser to install apps. → [Android Guide](https://kotone.hisameria.com/guide/android) |
| Windows | Installer / ZIP | Run the installer or extract the ZIP and launch the app. Because builds are unsigned, Windows SmartScreen may show a warning. |

- **SideStore (optional)**: If you already use SideStore, you can also import the IPA manually. However, **this method has not been verified on a physical device**. Initial SideStore setup also requires a PC. → [SideStore Guide](https://kotone.hisameria.com/guide/sidestore)
- **nightly**: Early-access development builds. Bugs or data inconsistencies may occur; stable releases are recommended for everyday use.

## Quick Tips

- Search and playback work without signing in or having YouTube Premium.
- Tap (or click) any lyric line to jump playback to that point.
- If lyrics are out of sync, you can adjust the timing offset per song; your adjustment is saved automatically.
- The app notifies you on launch when a new version is available. Check the [Changelog](https://kotone.hisameria.com/changelog) for details.

## Need Help?

- [FAQ](https://kotone.hisameria.com/#faq)
- [Install Guide FAQ](https://kotone.hisameria.com/guide/faq)
- [Bug Reports & Feature Requests (GitHub Issues)](https://github.com/Hisame1119/kotone/issues)

The web edition is not publicly distributed or linked; it is maintained as a link-only edition with web-specific limitations (no sign-in, no downloads/offline playback, no playback history, standard audio quality only, and no share actions; account-required actions point to the app download page).

## Privacy

Kotone contains no ads or analytics trackers. However, it communicates with external services as needed for its features:

- Track titles and artist names are sent to lyrics providers when searching for lyrics, and lyric lines are sent to translation/romanization services when filling in translations or romanization.
- Songs played while signed in are recorded in your YouTube watch history. Mobile provides a setting to disable this; the PC edition does not currently have a toggle.
- On PC, Discord Rich Presence (showing the currently playing track on Discord) is enabled by default and can be turned off in Settings. On Android, Discord Presence is off by default and can be enabled in Settings > Connections when using a build with Discord integration. On iOS, Discord Presence via PC Kotone is off by default and requires explicit pairing in Settings > Connections; playback metadata is end-to-end encrypted and relayed in memory for up to 90 seconds (never stored persistently or readable by the relay), with no Discord account linking.

For details, see the [Privacy Policy](https://kotone.hisameria.com/privacy) and the [PC Privacy Notice](pc/PRIVACY.md).

---

## For Developers

| Edition | Location | Stack | License |
| :--- | :--- | :--- | :--- |
| Mobile (iOS / Android) | `lib/` etc. | Flutter | MIT |
| PC (Windows) | [`pc/`](pc/) | Rust (fork of [`grapedjuice/ytm-rs`](https://github.com/grapedjuice/ytm-rs)) | GPL-3.0-only |

The mobile app is independently designed and implemented and shares no code with the PC edition. The shortest way to run the mobile app on Windows is:

```powershell
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
flutter run -d windows
```

- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) — Development setup, iOS builds, and signing (Japanese)
- [docs/SPEC.md](docs/SPEC.md) — Requirements, architecture, lyrics specification, and performance design (Japanese)
- [docs/COMMON_SPEC.md](docs/COMMON_SPEC.md) — Shared implementation invariants (Japanese)
- [docs/INDEX.md](docs/INDEX.md) — Documentation index (Japanese)
- [pc/README.md](pc/README.md) — PC edition build instructions

## License & Credits

### License

- **Mobile (iOS / Android, `lib/`, etc.)**: Released under the **MIT License** ([LICENSE](LICENSE)). It is an independent component that shares or links no code with `pc/`.
- **PC (Windows, [`pc/`](pc/))**: Derivative work based on [`grapedjuice/ytm-rs`](https://github.com/grapedjuice/ytm-rs), released under the **GNU General Public License v3.0 (GPL-3.0-only)** ([`pc/LICENSE`](pc/LICENSE) · [`pc/NOTICE`](pc/NOTICE)).
- All lyrics features are provided free of charge.
- **Unison Community License Notice**:
  - Data from the [Unison](https://unison.betterlyrics.org/) API used by this app is governed by the **Unison Community License**.
  - Use is limited to individuals (personal use and non-commercial projects), non-profit organizations, educational/public institutions, and open-source projects that publish their source code under an OSI-approved license and provide lyrics free of charge. **Commercial use by corporations or for-profit organizations (including free apps) is prohibited.**
  - In-app, whenever Unison-sourced lyrics are displayed, a link to Unison and submitter credit (`submitter.displayName` / curator page) are shown at the bottom of the lyrics screen.

Rights to all lyrics remain with their respective copyright holders.

### Acknowledgments

- [flutter_chrome_cast](https://github.com/felnanuke2/flutter_google_cast) — Google Cast plugin (BSD-3-Clause, copy in [`third_party/`](third_party/flutter_chrome_cast/)). It uses the Google Cast SDK, which is subject to Google's terms
- [grapedjuice/ytm-rs](https://github.com/grapedjuice/ytm-rs) — Inspiration for the YouTube Music client architecture and synced lyrics experience, and upstream base of the PC edition
- [Better Lyrics](https://better-lyrics.boidu.dev/) / [Unison](https://unison.betterlyrics.org/) — Rich synced TTML lyrics ecosystem and community lyrics data
- [LRCLIB](https://lrclib.net/) — Line-synced and plain lyrics API
