import 'dart:io';

import 'mock_video_backend.dart';
import 'native_video_backend.dart';
import 'noop_video_backend.dart';
import 'video_backend.dart';

VideoPlaybackBackend createPlatformVideoBackend() {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return MockVideoBackend();
  }
  if (Platform.isIOS || Platform.isAndroid) {
    return NativeVideoBackend();
  }
  return NoopVideoBackend();
}
