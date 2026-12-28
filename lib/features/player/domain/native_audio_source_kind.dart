/// How the native engine is given a source (#263).
enum NativeAudioSourceKind {
  /// A fragmented MP4 stream wrapped in a byte-range HLS playlist.
  packaged,

  /// An HLS or DASH manifest URL.
  manifest,

  /// A progressive HTTP(S) stream handed over as is.
  http,

  /// A downloaded file.
  local,

  other;

  /// Whether the engine loads this source segment by segment, so that its
  /// buffered end tells where the loaded media stops.
  bool isSegmented({required bool isLive}) =>
      !isLive && (this == packaged || this == manifest);
}
