import 'noop_video_backend.dart';
import 'video_backend.dart';

VideoPlaybackBackend createPlatformVideoBackend() => NoopVideoBackend();
