import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:ytm_lyrics_ios/features/player/data/native_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';

void main() {
  test('buildNativeAudioSource uses HlsAudioSource with headers for HLS playlists', () {
    const hlsUrl =
        'https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/234/playlist/index.m3u8';
    final source = buildNativeAudioSource(
      hlsUrl,
      headers: const {'User-Agent': YtmInnerTubeClient.visionOsUserAgent},
    );

    expect(source, isA<HlsAudioSource>());
    expect(source.uri.toString(), hlsUrl);
    expect(source.headers?['User-Agent'], YtmInnerTubeClient.visionOsUserAgent);
  });

  test('buildNativeAudioSource enables Darwin precise timing for HTTP progressive MP4 fallback', () {
    const mp4Url =
        'https://rr1---sn-test.googlevideo.com/videoplayback?itag=140&mime=audio%2Fmp4';
    final source = buildNativeAudioSource(
      mp4Url,
      headers: const {'User-Agent': YtmInnerTubeClient.visionOsUserAgent},
    );

    expect(source, isA<ProgressiveAudioSource>());
    final progressive = source as ProgressiveAudioSource;
    expect(
      progressive.options?.darwinAssetOptions?.preferPreciseDurationAndTiming,
      isTrue,
    );
    expect(
      progressive.headers?['User-Agent'],
      YtmInnerTubeClient.visionOsUserAgent,
    );
  });

  test(
    'buildNativeAudioSource preserves local asset URIs without remote headers',
    () {
      final assetSource = buildNativeAudioSource(
        'asset:///assets/audio/demo.mp3',
      );
      expect(assetSource, isA<UriAudioSource>());
      expect(assetSource.headers, isNull);
      if (assetSource is ProgressiveAudioSource) {
        expect(assetSource.options, isNull);
      }
    },
  );

  test('buildNativeAudioSource enables Darwin precise timing for downloaded local files', () {
    // ダウンロード済み曲（断片化 MP4 を保存した .m4a）でも、シークバーが
    // 実音声の長さと同期するようストリーミングと同じ precise timing を付ける。
    final fileSource = buildNativeAudioSource('file:///tmp/demo.m4a');
    expect(fileSource, isA<ProgressiveAudioSource>());
    expect(fileSource.headers, isNull);
    final progressive = fileSource as ProgressiveAudioSource;
    expect(
      progressive.options?.darwinAssetOptions?.preferPreciseDurationAndTiming,
      isTrue,
    );
  });
}
