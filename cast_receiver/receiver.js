// Connects the Cast SDK to the session. Nothing that identifies a song may be logged.
import { NAMESPACE } from './protocol.js?v=2';
import { Session } from './session.js?v=2';
import { View } from './view.js?v=2';

const media = document.getElementById('media');
const view = new View();
const { framework } = cast;
const { messages, events, system } = framework;
const context = framework.CastReceiverContext.getInstance();
const manager = context.getPlayerManager();
manager.setMediaElement(media);

// The media clock moves in steps on some TVs, so fill in between.
let lastTime = -1;
let lastAt = 0;
function positionMs() {
  const t = media.currentTime;
  if (t !== lastTime || media.paused) {
    lastTime = t;
    lastAt = performance.now();
    return t * 1000;
  }
  return t * 1000 + Math.min(performance.now() - lastAt, 400);
}

const player = {
  load(item, atMs, play) {
    const info = new messages.MediaInformation();
    info.contentId = item.id;
    info.contentUrl = item.url;
    info.contentType = item.mime;
    info.streamType = messages.StreamType.BUFFERED;
    if (item.durationMs) info.duration = item.durationMs / 1000;
    info.metadata = new messages.MusicTrackMediaMetadata();
    info.metadata.title = item.title;
    info.metadata.artist = item.artist;
    if (item.art) info.metadata.images = [new messages.Image(item.art)];
    const request = new messages.LoadRequestData();
    request.media = info;
    request.autoplay = play;
    request.currentTime = atMs / 1000;
    return manager.load(request);
  },
  play: () => manager.play(),
  pause: () => manager.pause(),
  seek: (ms) => manager.seek(ms / 1000),
  stop: () => manager.stop(),
  positionMs,
  durationMs: () => (Number.isFinite(media.duration) ? media.duration * 1000 : 0),
};

const session = new Session({
  player,
  view,
  send: (m) => {
    if (context.getSenders().length) context.sendCustomMessage(NAMESPACE, undefined, m);
  },
});
session.hasSender = () => context.getSenders().length > 0;

const { EventType } = events;
const loadId = () => manager.getMediaInformation()?.contentId;
manager.addEventListener(EventType.PLAYING, () => session.onPlaying(loadId()));
manager.addEventListener(EventType.PAUSE, (e) => session.onPaused(loadId(), e.ended === true || media.ended));
manager.addEventListener(EventType.BUFFERING, () => session.onBuffering());
manager.addEventListener(EventType.ERROR, () => session.onError(loadId()));
// The media information may already be gone when a song ends, so remember which one was playing.
let playingId;
manager.addEventListener(EventType.PLAYING, () => (playingId = loadId()));
manager.addEventListener(EventType.MEDIA_FINISHED, (e) => {
  if (e.endedReason === events.EndedReason.END_OF_STREAM) session.onFinished(playingId);
});
context.addEventListener(system.EventType.SENDER_CONNECTED, () => session.report());
context.addCustomMessageListener(NAMESPACE, (e) => session.handle(e.data));
setInterval(() => {
  if (session.status === 'playing') session.report();
}, 1000);

view.idle();
view.start(() => session.lyricsPositionMs);
const options = new framework.CastReceiverOptions();
options.customNamespaces = { [NAMESPACE]: system.MessageType.JSON };
context.start(options);
