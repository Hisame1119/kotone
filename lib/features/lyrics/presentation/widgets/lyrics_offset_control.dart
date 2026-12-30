import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../l10n/app_l10n.dart';

/// Signed offset number without a unit: `+500`, `-10`, `0`.
String formatSignedOffset(int ms) => ms > 0 ? '+$ms' : '$ms';

/// Signed offset with its unit: `+500 ms`, `-10 ms`, `0 ms`.
String formatSignedOffsetMs(int ms) => '${formatSignedOffset(ms)} ms';

/// Keeps a signed number readable inside right-to-left text, where the sign
/// would otherwise move behind the digits. Unchanged in left-to-right text.
String isolateOffsetText(BuildContext context, String text) =>
    Directionality.of(context) == TextDirection.rtl
    ? '\u2066$text\u2069'
    : text;

/// Shared control for a lyrics timing offset (per-track and global).
///
/// Holds no state: the caller passes the stored value and saves changes.
/// [valueMs] may lie outside the slider range. The slider then stays at its
/// end while the real value is shown with a note, and the stored value only
/// changes when the user moves the slider inward, uses a step button or resets.
class LyricsOffsetControl extends StatelessWidget {
  const LyricsOffsetControl({
    super.key,
    required this.keyPrefix,
    required this.title,
    required this.valueMs,
    required this.sliderMinMs,
    required this.sliderMaxMs,
    required this.minMs,
    required this.maxMs,
    required this.onChanged,
    required this.onAdjust,
    required this.onReset,
    this.modeLabel,
    this.modeIcon,
    this.summary,
    this.compact = false,
    this.enabled = true,
  });

  /// Step of the `-10 ms` / `+10 ms` buttons (the finest adjustment).
  static const int buttonStepMs = 10;

  /// Step of the slider (coarse adjustment).
  static const int sliderStepMs = 50;

  /// Prefix of the keys of the inner parts (`<prefix>_slider` and so on).
  final String keyPrefix;
  final String title;
  final int valueMs;
  final int sliderMinMs;
  final int sliderMaxMs;

  /// Range of values that can be stored. May be wider than the slider.
  final int minMs;
  final int maxMs;

  final ValueChanged<int> onChanged;
  final ValueChanged<int> onAdjust;
  final VoidCallback onReset;

  /// Optional indicator showing which mode (Song / Video) is being adjusted.
  final String? modeLabel;
  final IconData? modeIcon;

  /// Optional "global + this track = total" line.
  final String? summary;

  /// One-row layout for short screens: title, value and controls only, without
  /// the hint, range note and [summary].
  final bool compact;

  /// `false` keeps the value visible but blocks every change.
  final bool enabled;

  static int _snap(double value) =>
      (value / sliderStepMs).round() * sliderStepMs;

  @override
  Widget build(BuildContext context) {
    if (compact) return _buildCompact(context);
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    final sliderMs = valueMs.clamp(sliderMinMs, sliderMaxMs);
    final isOutsideSlider = sliderMs != valueMs;
    final modeLabel = this.modeLabel;
    final modeIcon = this.modeIcon;
    final summary = this.summary;
    final noteStyle = TextStyle(fontSize: 12, color: surface.fg(0.58));

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  key: Key('${keyPrefix}_title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formatSignedOffsetMs(valueMs),
                key: Key('${keyPrefix}_value'),
                maxLines: 1,
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: surface.fg(0.70),
                ),
              ),
              _buildReset(l10n.settingsLyricsOffsetReset),
            ],
          ),
          if (modeLabel != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (modeIcon != null) ...[
                    ExcludeSemantics(
                      child: Icon(modeIcon, size: 14, color: surface.fg(0.76)),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      modeLabel,
                      key: Key('${keyPrefix}_mode'),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: surface.fg(0.76),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Text(
            l10n.lyricsOffsetDirectionHint,
            key: Key('${keyPrefix}_hint'),
            style: noteStyle,
          ),
          if (isOutsideSlider)
            Text(
              l10n.lyricsOffsetOutsideSliderRange,
              key: Key('${keyPrefix}_range_note'),
              style: noteStyle,
            ),
          if (summary != null)
            Text(
              summary,
              key: Key('${keyPrefix}_total_summary'),
              style: noteStyle,
            ),
          _buildSlider(context),
          Row(
            children: [
              Expanded(child: _buildStep(-buttonStepMs, 'minus$buttonStepMs')),
              const SizedBox(width: 8),
              Expanded(child: _buildStep(buttonStepMs, 'plus$buttonStepMs')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCompact(BuildContext context) {
    final surface = context.kotoneTheme;
    final modeLabel = this.modeLabel;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  key: Key('${keyPrefix}_title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Row(
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          formatSignedOffsetMs(valueMs),
                          key: Key('${keyPrefix}_value'),
                          maxLines: 1,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: surface.fg(0.70),
                          ),
                        ),
                      ),
                    ),
                    if (modeLabel != null) ...[
                      const SizedBox(width: 8),
                      if (modeIcon != null) ...[
                        ExcludeSemantics(
                          child: Icon(
                            modeIcon,
                            size: 14,
                            color: surface.fg(0.76),
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        flex: 2,
                        child: Text(
                          modeLabel,
                          key: Key('${keyPrefix}_mode'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: surface.fg(0.76),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _buildStep(-buttonStepMs, 'minus$buttonStepMs'),
          Expanded(child: _buildSlider(context)),
          _buildStep(buttonStepMs, 'plus$buttonStepMs'),
          _buildReset(context.l10n.settingsLyricsOffsetReset),
        ],
      ),
    );
  }

  Widget _buildSlider(BuildContext context) {
    final sliderMs = valueMs.clamp(sliderMinMs, sliderMaxMs);
    return Slider(
      key: Key('${keyPrefix}_slider'),
      min: sliderMinMs.toDouble(),
      max: sliderMaxMs.toDouble(),
      divisions: (sliderMaxMs - sliderMinMs) ~/ sliderStepMs,
      value: sliderMs.toDouble(),
      label: isolateOffsetText(context, formatSignedOffsetMs(valueMs)),
      semanticFormatterCallback: (value) => formatSignedOffsetMs(
        value.round() == sliderMs ? valueMs : _snap(value),
      ),
      onChanged: !enabled
          ? null
          : (value) {
              final next = _snap(value);
              // Touching the end where an out-of-range value is pinned must
              // not overwrite the stored value.
              if (next != sliderMs) onChanged(next);
            },
    );
  }

  Widget _buildReset(String label) {
    final onPressed = !enabled || valueMs == 0 ? null : onReset;
    final modeLabel = this.modeLabel;
    final semanticLabel = modeLabel == null
        ? '$title\n$label'
        : '$title\n$modeLabel\n$label';
    return Semantics(
      container: true,
      button: true,
      enabled: onPressed != null,
      label: semanticLabel,
      onTap: onPressed,
      excludeSemantics: true,
      child: IconButton(
        key: Key('${keyPrefix}_reset'),
        tooltip: label,
        padding: EdgeInsets.zero,
        constraints: kMinTapTargetConstraints,
        onPressed: onPressed,
        icon: const Icon(Icons.restart_alt_rounded, size: 18),
      ),
    );
  }

  Widget _buildStep(int deltaMs, String suffix) {
    final canStep =
        enabled && (deltaMs < 0 ? valueMs > minMs : valueMs < maxMs);
    return OutlinedButton(
      key: Key('${keyPrefix}_$suffix'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, kMinTapTarget),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      onPressed: canStep ? () => onAdjust(deltaMs) : null,
      child: Text(
        formatSignedOffsetMs(deltaMs),
        maxLines: 1,
        softWrap: false,
        textDirection: TextDirection.ltr,
      ),
    );
  }
}
