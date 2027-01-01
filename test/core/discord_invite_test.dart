import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/core/discord_invite.dart';

void main() {
  group('validDiscordInviteUri', () {
    test('configured invite URL is valid', () {
      expect(validDiscordInviteUri(), isNotNull);
      expect(validDiscordInviteUri()!.host, 'discord.gg');
    });

    test('accepts the shared valid forms', () {
      for (final raw in [
        'https://discord.gg/abc123',
        'https://discord.com/invite/abc123',
        'https://www.discord.com/invite/abc123',
        '  https://discord.gg/abc123  ',
      ]) {
        expect(validDiscordInviteUri(raw), isNotNull, reason: raw);
      }
      expect(
        validDiscordInviteUri('  https://discord.gg/abc123  ').toString(),
        'https://discord.gg/abc123',
      );
    });

    test('rejects empty, whitespace, and malformed values', () {
      for (final raw in [
        '',
        '   ',
        'not a url',
        'http://discord.gg/abc123',
        'https://example.com/abc123',
        'https://discord.gg/',
        'https://discord.gg',
        'https://discord.com/abc123',
        'https://discord.com/invite/',
        'https://discord.gg/a/b',
        'https://discord.gg/abc&calc',
        'https://user@discord.gg/abc123',
        'https://discord.gg:8443/abc123',
        'https://discord.gg/abc123?x=1',
        'https://discord.gg/abc123#frag',
      ]) {
        expect(validDiscordInviteUri(raw), isNull, reason: raw);
      }
    });
  });
}
