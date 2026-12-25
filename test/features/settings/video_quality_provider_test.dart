import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/platform/web_runtime.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/video_quality_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugIsWebOverride = null;
  });

  test('defaults to auto quality', () {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(videoQualityProvider), VideoQuality.auto);
    expect(VideoQuality.auto.maxHeight, isNull);
    expect(VideoQuality.low.maxHeight, 360);
    expect(VideoQuality.standard.maxHeight, 720);
    expect(VideoQuality.high.maxHeight, 1080);
  });

  test('restores saved quality and persists changes', () async {
    SharedPreferences.setMockInitialValues({'video_quality_v1': 'standard'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(videoQualityProvider);
    final notifier = container.read(videoQualityProvider.notifier);
    await notifier.whenLoaded;
    expect(notifier.isLoaded, isTrue);
    expect(container.read(videoQualityProvider), VideoQuality.standard);

    await notifier.setQuality(VideoQuality.low);
    expect(container.read(videoQualityProvider), VideoQuality.low);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('video_quality_v1'), 'low');
  });

  test('invalid stored value falls back to auto', () async {
    SharedPreferences.setMockInitialValues({'video_quality_v1': '4k_ultra'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(videoQualityProvider);
    await container.read(videoQualityProvider.notifier).whenLoaded;
    expect(container.read(videoQualityProvider), VideoQuality.auto);
  });

  test('user change before initial load is not overwritten', () async {
    SharedPreferences.setMockInitialValues({'video_quality_v1': 'low'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(videoQualityProvider);
    final notifier = container.read(videoQualityProvider.notifier);
    final change = notifier.setQuality(VideoQuality.high);
    expect(notifier.isLoaded, isTrue);
    await change;
    await Future<void>.delayed(Duration.zero);
    expect(container.read(videoQualityProvider), VideoQuality.high);
  });

  test('reloadFromPrefs applies updated value and resets on removal', () async {
    SharedPreferences.setMockInitialValues({'video_quality_v1': 'low'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(videoQualityProvider);
    final notifier = container.read(videoQualityProvider.notifier);
    await notifier.whenLoaded;
    expect(container.read(videoQualityProvider), VideoQuality.low);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('video_quality_v1', 'high');
    await notifier.reloadFromPrefs();
    expect(container.read(videoQualityProvider), VideoQuality.high);

    await prefs.remove('video_quality_v1');
    await notifier.reloadFromPrefs();
    expect(container.read(videoQualityProvider), VideoQuality.auto);
  });

  test('web runtime stays auto and ignores writes', () async {
    debugIsWebOverride = true;
    SharedPreferences.setMockInitialValues({'video_quality_v1': 'low'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(videoQualityProvider), VideoQuality.auto);
    final notifier = container.read(videoQualityProvider.notifier);
    expect(notifier.isLoaded, isTrue);
    await notifier.setQuality(VideoQuality.high);
    expect(container.read(videoQualityProvider), VideoQuality.auto);
    await notifier.reloadFromPrefs();
    expect(container.read(videoQualityProvider), VideoQuality.auto);
  });
}
