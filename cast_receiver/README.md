# Kotone Cast receiver

The page a Google Cast device opens when Kotone casts to it. Plain HTML, CSS and JavaScript with no build step and no dependencies besides the Google Cast Web Receiver SDK.

| File | Role |
| --- | --- |
| `protocol.js` | Message validation, play order, lyrics store. No DOM, no SDK |
| `session.js` | Turns messages and player events into playback. No DOM, no SDK |
| `view.js` | Draws the screen |
| `receiver.js` | Connects the SDK, the session and the view |
| `demo.html` | Layout check in a desktop browser with made-up lines. Do not upload |

Upload `index.html`, `receiver.css`, `protocol.js`, `session.js`, `view.js` and `receiver.js` together.

TVs may keep the scripts and the stylesheet for hours. Raise the number in every `?v=` whenever one of them changes, and upload `index.html` last.

## Messages

Everything goes through the channel `urn:x-cast:kotone.player` as JSON with `v: 1`. The phone owns the play order; the TV only walks through the list it was given, so it keeps playing while the phone is locked.

| From the phone | Content |
| --- | --- |
| `hello` | Asks for a `state` |
| `load` | `item`, `pos` (ms), `play` |
| `upcoming` | `after` (key of the current item), `items` (up to 10), `loop` (repeat the current item) |
| `play` / `pause` / `stop` / `seek` (`pos`) | Playback |
| `sleep` | `ms` until the TV pauses, `null` to cancel |
| `lyrics` | One chunk: `key`, `rev`, `i`, `n`, `data` |
| `offset` / `tvOffset` | Timing of one song / of this TV, in ms. Positive is earlier |

An item is `key`, `url`, `alt`, `mime`, `title`, `artist`, `art`, `dur`. Repeats of an item get the key `key#1`, `key#2` and so on.

| From the TV | Content |
| --- | --- |
| `state` | `key`, `status` (`idle`, `loading`, `playing`, `paused`, `ended`, `error`), `play`, `pos`, `dur`, `left`. Sent on every change, every second while playing, and when a phone connects |
| `rejected` | The item in `load` was not acceptable |

## Rules

- Never send account data, cookies or headers to the TV.
- Received strings are written as text, never as HTML. Links must be `https:`, audio must come from `googlevideo.com`.
- Never log titles, ids or addresses.
- The page needs `www.gstatic.com` and `ajax.googleapis.com` for the SDK, `*.googlevideo.com` for audio and `https:` images. `index.html` allows only these.

## Tests

`npm test` in this folder, or `node --test cast_receiver/test/*.test.mjs` from the repository root.
