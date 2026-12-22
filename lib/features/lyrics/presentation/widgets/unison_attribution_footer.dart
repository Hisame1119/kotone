import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../l10n/app_l10n.dart';
import '../../domain/lyrics_models.dart';

/// 歌詞リスト末尾に表示するプロバイダ帰属・Unison Community License クレジット・
/// スコア/報告/リクエストフッター。投票ボタンは歌詞ヘッダーに置く。
class UnisonAttributionFooter extends StatefulWidget {
  const UnisonAttributionFooter({
    super.key,
    required this.source,
    this.videoId,
    this.attribution,
    this.confidence,
    this.score,
    this.hasReported = false,
    this.onReport,
    this.canRequestLyrics = false,
    this.isRequestingLyrics = false,
    this.isLyricsRequested = false,
    this.requestCount,
    this.onRequestLyrics,
  });

  final LyricsProviderType source;

  /// 表示中の曲の videoId。Unison のクレジットリンク（`/song/<videoId>`）に使う。
  final String? videoId;
  final LyricsAttribution? attribution;
  final String? confidence;
  final int? score;
  final bool hasReported;
  final VoidCallback? onReport;
  final bool canRequestLyrics;
  final bool isRequestingLyrics;
  final bool isLyricsRequested;
  final int? requestCount;
  final VoidCallback? onRequestLyrics;

  @override
  State<UnisonAttributionFooter> createState() =>
      _UnisonAttributionFooterState();
}

class _UnisonAttributionFooterState extends State<UnisonAttributionFooter> {
  bool _isHovered = false;

  Future<void> _openUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // テスト環境やランチャー未対応環境では無視
    }
  }

  @override
  Widget build(BuildContext context) {
    final attr = widget.attribution;
    final providerName = attr?.providerName ?? widget.source.displayName;
    final providerUrl = attr?.creditUrl(videoId: widget.videoId);
    // Unison は Better Lyrics 指定の「Lyrics from Unison」表記にする。
    final creditLead = attr?.isUnison == true
        ? 'Lyrics from'
        : 'Lyrics provided by';
    final submitterName = attr?.submitterDisplayName;
    final submitterUrl = attr?.submitterProfileUrl;
    final confidence = widget.confidence;
    final isUnisonWithId =
        widget.source == LyricsProviderType.unison &&
        attr?.unisonLyricsId != null;
    // 投票はヘッダーへ移したため、フッターはスコアと報告のみ。
    final showScoreAndReport =
        isUnisonWithId && (widget.score != null || widget.onReport != null);
    final showRequestAction =
        widget.source != LyricsProviderType.unison &&
        widget.canRequestLyrics &&
        widget.onRequestLyrics != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 32, 6, 48),
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: AnimatedOpacity(
          opacity: (_isHovered || showScoreAndReport || showRequestAction)
              ? 0.96
              : 0.65,
          duration: const Duration(milliseconds: 200),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: _isHovered ? 0.08 : 0.05),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.white.withValues(alpha: _isHovered ? 0.16 : 0.10),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.lyrics_outlined,
                        size: 16,
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Text(
                              creditLead,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                            if (providerUrl != null)
                              InkWell(
                                key: const Key('footer_provider_link'),
                                onTap: () => _openUrl(providerUrl),
                                borderRadius: BorderRadius.circular(6),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 2,
                                    vertical: 1,
                                  ),
                                  child: Text(
                                    providerName,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF93C5FD),
                                      decoration: TextDecoration.underline,
                                      decorationColor: Color(0xFF93C5FD),
                                    ),
                                  ),
                                ),
                              )
                            else
                              Text(
                                providerName,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            if (confidence != null &&
                                confidence.trim().isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'confidence: ${confidence.trim()}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white.withValues(alpha: 0.80),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (submitterName != null && submitterName.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const SizedBox(width: 24),
                        Text(
                          'Synced by ',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                        if (submitterUrl != null)
                          Flexible(
                            child: InkWell(
                              onTap: () => _openUrl(submitterUrl),
                              borderRadius: BorderRadius.circular(6),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: 1,
                                ),
                                child: Text(
                                  submitterName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFFC4B5FD),
                                    decoration: TextDecoration.underline,
                                    decorationColor: Color(0xFFC4B5FD),
                                  ),
                                ),
                              ),
                            ),
                          )
                        else
                          Flexible(
                            child: Text(
                              submitterName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (attr?.isUnison == true) ...[
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 24),
                      child: Text(
                        context.l10n.unisonLicenseNotice,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.54),
                        ),
                      ),
                    ),
                  ],
                  if (showScoreAndReport) ...[
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 24),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (widget.score != null)
                            _FooterActionChip(
                              buttonKey: const Key('footer_unison_score'),
                              icon: Icons.thumb_up_outlined,
                              label: context.l10n.playerLyricsVoteScore(
                                widget.score!,
                              ),
                              active: false,
                              activeColor: const Color(0xFF4ADE80),
                              onTap: null,
                            ),
                          if (widget.onReport != null)
                            _FooterActionChip(
                              buttonKey: const Key('footer_unison_report_btn'),
                              icon: widget.hasReported
                                  ? Icons.flag_rounded
                                  : Icons.flag_outlined,
                              label: widget.hasReported
                                  ? context.l10n.playerLyricsReported
                                  : context.l10n.playerLyricsReport,
                              active: widget.hasReported,
                              activeColor: const Color(0xFFFBBF24),
                              onTap: widget.hasReported
                                  ? null
                                  : widget.onReport,
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (showRequestAction) ...[
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 24),
                      child: _FooterActionChip(
                        buttonKey: const Key('footer_unison_request_btn'),
                        icon: widget.isLyricsRequested
                            ? Icons.check_circle_outline_rounded
                            : Icons.add_comment_outlined,
                        label: widget.isRequestingLyrics
                            ? context.l10n.lyricsRequestSending
                            : widget.isLyricsRequested
                            ? (widget.requestCount != null
                                  ? context.l10n.lyricsRequestedUnisonCount(
                                      widget.requestCount!,
                                    )
                                  : context.l10n.lyricsRequestedUnison)
                            : context.l10n.lyricsRequestUnison,
                        active: widget.isLyricsRequested,
                        activeColor: const Color(0xFF93C5FD),
                        onTap:
                            (widget.isRequestingLyrics ||
                                widget.isLyricsRequested)
                            ? null
                            : widget.onRequestLyrics,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FooterActionChip extends StatelessWidget {
  const _FooterActionChip({
    this.buttonKey,
    required this.icon,
    required this.label,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  final Key? buttonKey;
  final IconData icon;
  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = active ? activeColor : Colors.white.withValues(alpha: 0.84);
    final bg = active
        ? activeColor.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.08);
    final border = active
        ? activeColor.withValues(alpha: 0.48)
        : Colors.white.withValues(alpha: 0.16);

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: buttonKey,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  softWrap: true,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
