import 'dart:async';

import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';

/// Mock backends do not advance by themselves, so waiting for the playing
/// stream to reach the meeting point would only add real time to every test.
/// Tests of the line-up itself set their own lead.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  PlayerController.handoffLead = Duration.zero;
  await testMain();
}
