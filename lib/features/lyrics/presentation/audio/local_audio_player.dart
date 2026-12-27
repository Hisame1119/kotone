import 'dart:typed_data';

import '../../../../core/app_message.dart';

import 'local_audio_player_stub.dart'
    if (dart.library.js_interop) 'local_audio_player_web.dart'
    as impl;

/// 音声ファイル内のコンテナ／タグから抽出されたメタデータ。
class ExtractedAudioMetadata {
  const ExtractedAudioMetadata({
    this.coverArtBytes,
    this.coverArtMimeType,
    this.title,
    this.artist,
    this.album,
  });

  final Uint8List? coverArtBytes;
  final String? coverArtMimeType;
  final String? title;
  final String? artist;
  final String? album;
}

/// ローカル検証用の音声プレイヤー抽象インターフェース。
///
/// Web（Chrome）上では `HTMLAudioElement` で `.opus` 等を再生し、
/// 非 Web 環境では安全な No-op スタブとして振る舞う。
abstract interface class LocalAudioPlayer {
  bool get isSupported;
  bool get isLoaded;
  bool get isPlaying;
  int get currentPositionMs;

  /// Buffered time ranges of the loaded source, in milliseconds.
  List<({int startMs, int endMs})> get bufferedRangesMs;
  int get durationMs;
  double get volume;
  AppMessage? get lastErrorMessage;

  void Function(int durationMs)? onMetadataLoaded;
  void Function(ExtractedAudioMetadata metadata)? onAudioMetadataExtracted;
  void Function(bool isPlaying)? onPlaybackStateChanged;
  void Function()? onEnded;
  void Function(AppMessage message)? onError;

  Future<void> loadUrl(String url, {String? fallbackUrl});
  Future<bool> play();
  void pause();
  void seekToMs(int ms);
  void setLooping(bool looping);
  void setVolume(double volume);
  void setPlaybackRate(double rate);
  void dispose();
}

LocalAudioPlayer createLocalAudioPlayer() => impl.createLocalAudioPlayer();
