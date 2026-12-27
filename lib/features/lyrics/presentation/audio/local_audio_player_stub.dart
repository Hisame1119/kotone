import '../../../../core/app_message.dart';
import 'local_audio_player.dart';

class _StubLocalAudioPlayer implements LocalAudioPlayer {
  @override
  bool get isSupported => false;

  @override
  bool get isLoaded => false;

  @override
  bool get isPlaying => false;

  @override
  int get currentPositionMs => 0;

  @override
  List<({int startMs, int endMs})> get bufferedRangesMs => const [];

  @override
  int get durationMs => 0;

  @override
  double get volume => 1.0;

  @override
  AppMessage? get lastErrorMessage => null;

  @override
  void Function(int durationMs)? onMetadataLoaded;

  @override
  void Function(ExtractedAudioMetadata metadata)? onAudioMetadataExtracted;

  @override
  void Function(bool isPlaying)? onPlaybackStateChanged;

  @override
  void Function()? onEnded;

  @override
  void Function(AppMessage message)? onError;

  @override
  Future<void> loadUrl(String url, {String? fallbackUrl}) async {}

  @override
  Future<bool> play() async => false;

  @override
  void pause() {}

  @override
  void seekToMs(int ms) {}

  @override
  void setLooping(bool looping) {}

  @override
  void setVolume(double volume) {}

  @override
  void setPlaybackRate(double rate) {}

  @override
  void dispose() {}
}

LocalAudioPlayer createLocalAudioPlayer() => _StubLocalAudioPlayer();
