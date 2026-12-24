import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../lyrics/domain/lyrics_models.dart';

/// Always-visible Unison Community License attribution bar for TV lyrics views.
///
/// Ensures the Unison link and submitter credit stay visible on screen without
/// requiring scrolling, while safely wrapping/truncating long submitter names
/// or URLs and isolating bidi text for RTL locales.
class TvUnisonAttributionBar extends StatelessWidget {
  const TvUnisonAttributionBar({
    super.key,
    required this.source,
    required this.attribution,
    this.videoId,
  });

  final LyricsProviderType source;
  final LyricsAttribution? attribution;
  final String? videoId;

  /// Returns a validated HTTPS Unison credit URL (`unison.betterlyrics.org`
  /// only), or null if absent or outside the allowed Unison host.
  static String? safeUnisonCreditUrl({
    required LyricsAttribution? attribution,
    String? videoId,
  }) {
    final raw = attribution?.creditUrl(videoId: videoId).trim();
    if (raw == null || raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme.toLowerCase() != 'https') return null;
    final host = uri.host.toLowerCase();
    if (host != 'unison.betterlyrics.org' &&
        !host.endsWith('.unison.betterlyrics.org')) {
      return null;
    }
    return uri.toString();
  }

  @override
  Widget build(BuildContext context) {
    final isUnison =
        source == LyricsProviderType.unison || attribution?.isUnison == true;
    if (!isUnison) return const SizedBox.shrink();

    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final submitter = attribution?.submitterDisplayName?.trim();
    final safeUrl = safeUnisonCreditUrl(
      attribution: attribution,
      videoId: videoId,
    );

    // Use Unicode First Strong Isolate (FSI..PDI) around embedded LTR names/URLs
    // so RTL locales such as Arabic render cleanly without visual reordering.
    String isolateLtr(String value) => '\u2066$value\u2069';

    return Container(
      key: const Key('tv_unison_attribution_bar'),
      width: double.infinity,
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: 14,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: surface.elevatedBg.withValues(alpha: 0.84),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: surface.hairline(0.14)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            l10n.tvLyricsAttributionFrom('Unison'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: surface.fg(0.90),
            ),
          ),
          if (submitter != null && submitter.isNotEmpty)
            Text(
              l10n.tvLyricsAttributionSyncedBy(isolateLtr(submitter)),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: surface.fg(0.75)),
            ),
          if (safeUrl != null)
            Text(
              isolateLtr(safeUrl),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: surface.accent,
                decoration: TextDecoration.underline,
                decorationColor: surface.accent.withValues(alpha: 0.65),
              ),
            ),
        ],
      ),
    );
  }
}
