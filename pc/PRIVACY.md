# Privacy — Kotone (PC)

Kotone for PC has no account of its own and collects nothing about you for
the developer. It contains no analytics, advertising, or crash-reporting
SDKs, and sends no usage data to the developer. It only talks to the
services below, and only for the features that need them. As with any
internet connection, each service's servers can see your IP address and
when you connect.

Defaults below are the out-of-the-box settings; where a setting exists, it
is named so you can change it.

## YouTube Music and Google

`music.youtube.com`, `youtube.com`, `youtubei.googleapis.com`,
`googlevideo.com`, `googleusercontent.com`, and `accounts.google.com` are
contacted for browsing, search, playback, likes, playlists, uploads, and
sign-in. While you are signed in, playing a song also sends YouTube's
statistics pings: one when playback starts, and further pings while it
plays covering the stretch you have listened to (including playback
position). These feed your YouTube Music watch history and
recommendations, as on music.youtube.com. There is no setting in the
app to turn these pings off.

Your sign-in cookie and related secrets stay on your PC, in a vault backed
by your OS keyring (Credential Manager, Keychain, or your Linux keyring).
Where no keyring is available, the vault falls back to a DPAPI-encrypted
file on Windows or a `0600`-permission file elsewhere. Sign-in details are
sent only to Google / YouTube — with one exception: when the fallback
yt-dlp path is used for playback (see "Downloads of helper programs"
below), the signed-in session is passed to yt-dlp on your own PC as a
temporary cookies file that exists only for the duration of that call.

## Lyrics sources

Lyrics are fetched from several sources. What each source receives:

- **Better Lyrics** (`api.betterlyrics.org`, its official public lyrics
  API, **on by default**) receives the song's title, artist, album, and
  length to find synced lyrics. It does not receive the video ID. It sees your IP address, which
  it uses to limit requests. The app asks no other Better Lyrics lyrics
  server, directly or through a proxy.
- **Unison** (`unison.betterlyrics.org`, Better Lyrics' community lyrics
  service, **on by default**) receives the song's YouTube video ID, title,
  artist, album, and length to find synced lyrics. Once you have a Unison identity (created
  the first time you vote, request, or report), fetches also carry your
  key ID (`X-Key-ID`), so Unison can link fetches with your votes,
  requests, and reports as the same person. Lyric lines are also sent to
  Unison when you turn on translation or romanization. Votes, requests
  (song details and thumbnail URL), and reports (reason and details) are
  sent with a signature. Your key ID may be shown publicly in submitter
  credits and on curator pages.
- **LRCLIB** (`lrclib.net`, on by default) receives the song's title and
  artist to find lyrics; a manual lyrics search also sends the album,
  if you supplied one. It does not receive the length.
- **NetEase** (`music.163.com`, **off by default**) receives search terms
  derived from the song title and artist when enabled.

### What turning a lyrics source off actually does

This is not uniform, and it matters:

- For **Better Lyrics, Unison, and LRCLIB**, turning the source off in
  settings only excludes its lyrics from display. Fetching from those
  services still happens.
- For **NetEase**, turning it off stops fetching from NetEase as well —
  but NetEase has three variants in the source list (word-synced, synced,
  and plain), and fetching stops only when all three are off. They are
  all off by default.

If you do not want a service contacted at all, this distinction is the
current behavior; there is no setting that fully stops Better Lyrics,
Unison, or LRCLIB fetching while lyrics are enabled.

### Unison identity storage

Your Unison identity — including its **private key** — is stored as plain
text in `unison_identity.json` in the app's data folder. Anyone who can
read that file can act as your Unison identity, so treat it like a
password file and do not share exports of it. Clearing the cache does not
delete it. Deleting the file manually is the only way to remove it; quit
the app first, then delete the file, so the running app does not write it
back. The next vote, request, or report then creates a new identity with
a new key ID.

## Translation and romanization

Translation and romanization are **both on by default**. Lyric lines are
sent to Unison for translation and romanization, and lines Unison cannot
handle go to **Google Translate** (`translate.googleapis.com`,
`clients5.google.com`). You can turn each off in **Settings › Lyrics**
(**Translation** and **Romanization**); with both off, lyric lines are not
sent for translation or romanization. Translations and romanization that
ship with the lyrics themselves need no sending.

## Other services

- **Apple Music Canvas** (animated covers, **off by default**): when
  enabled, song details are used to look up animated artwork from Apple.
- **SponsorBlock** (`sponsor.ajay.app`, **off by default**): when enabled,
  receives the first four characters of a hash of the video's ID, to find
  non-music parts of music videos to skip. It never sees which video is
  playing.
- **Last.fm** (`ws.audioscrobbler.com`), only after you connect your
  Last.fm account, receives the songs you play (title, artist, album,
  length, and when you played them).
- **ListenBrainz** (`api.listenbrainz.org`, or the server you enter), only
  after you connect your ListenBrainz account, receives the songs you
  play (title, artist, album, length, YouTube Music link, and when you
  played them).
- **Spotify** (`spotify.com`), only when you use **Transfer from
  Spotify**, to read the playlists you pick. Your Spotify sign-in stays
  on your PC. The transfer also downloads a public file from
  `code.thetadev.de` that it needs to read from Spotify.
- **Listen together** relay (`ytm-rs-jam.grapedjuice.workers.dev`, run on
  Cloudflare), only while you are in a room, receives the room code, the
  name you show in the room, the queue, and the play state. No audio and
  no account details go through it. Room data is deleted when the room
  ends. The relay counts rooms and how many people are in each, with no
  names.
- **Shazam** (`amp.shazam.com`, run by Apple), only when you use
  **Recognize song** (experimental), receives a fingerprint of up to 12
  seconds of what your computer is playing (the peaks of its sound, which
  cannot be played back), with a random ID and a fixed placeholder
  location, not yours. The recording itself never leaves your computer.
  What Shazam names is then looked up on YouTube Music in a signed-out
  search, and opened as a search in the app, which is signed in like any
  other search you make.
- **GitHub** (`github.com`, `api.github.com`): update checks are **on by
  default** (you can turn them off in **Settings › About › Updates**), and
  updates are downloaded from GitHub.
- **Discord**, through the Discord app on your PC: showing what you are
  playing is **on by default** and can be turned off in settings
  (**Settings › Connections › Discord**). By default it shows the song
  title, artist, and album, the cover art, and a progress bar (with the
  song's start and end times), plus a button linking to the song on
  YouTube Music, to people who can see your Discord status. What is shown
  can be reduced there, including hiding the details entirely.
- **AirPlay and Chromecast speakers on your local network** (**off by
  default**): only when **Settings › Playback › Find speakers on your
  network** is on does the app look for them (mDNS). The speaker you pick
  receives the music you play, the app's name, and your PC's network
  address. Nothing leaves your local network.
- **Remote control** is opt-in and listens on the loopback interface only,
  so it is reachable from your own PC, not from the network.

## Proxy

If you set a proxy in **Settings › Network › Proxy** (or use the system
proxy), everything the app fetches — songs, lyrics, sign-in, and Listen
together — goes through that proxy, so the proxy operator can see which
services you connect to, and the services see the proxy's address instead
of yours. With no proxy set, the app connects directly.

## Downloads of helper programs

Some playback paths download helper programs into the app's data folder:

- **yt-dlp** (and QuickJS where needed), from its latest GitHub release,
  the first time a fallback playback path needs it, refreshed weekly
  (QuickJS monthly).
- **Node.js**, from `nodejs.org`, the first time a song needs it and no
  Node or Deno is installed, checked monthly for a newer LTS.

Downloads are verified against the publisher's SHA-256 sums. These
requests reveal your IP address to GitHub / nodejs.org like any download.

## What stays on your PC

- **Lyrics cache**: fetched lyrics are cached for 28 days, up to 50 MB.
- **Translation cache**: cached for 28 days.
- **Custom lyrics** you add are kept indefinitely until you delete them.
- **Downloads**: downloaded songs keep a lyrics JSON file alongside them
  until the song is deleted. Lyrics are also embedded as a tag in the
  audio file itself — synced (LRC) by default, configurable to plain text
  or off in settings. If you share or copy a downloaded audio file, the
  embedded lyrics go with it.
- **Settings, history, and library data** are stored in the app's data
  folder. Clearing the cache does not delete your Unison identity (see
  above) or your downloads.

## Feedback

Kotone for PC has no in-app feedback form. If you report a problem on
GitHub, what you post there is public.

## External terms and privacy documents

- Google Privacy Policy: <https://policies.google.com/privacy>
- YouTube Terms of Service: <https://www.youtube.com/t/terms>
- Better Lyrics: <https://betterlyrics.org/>
- Unison: <https://unison.betterlyrics.org/>
