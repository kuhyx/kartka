import 'package:design_system/design_system.dart';
import 'package:kartka/source_health/format.dart';
import 'package:kartka/source_health/ranking.dart';
import 'package:kartka/source_health/thresholds.dart';
import 'package:kartka/source_health/ui/health_badge.dart';
import 'package:kartka/source_health/ui/health_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A clock glyph and when the evaluator last ran, plus a warning mark once
/// results pass the stale limit.
class FreshnessLine extends StatelessWidget {
  /// Creates a line for results from [at], judged at [now].
  const new({
    required this.at,
    required this.now,
    this.compact = false,
    super.key,
  });

  /// Kept to one line (the stamp shrinks first), for the Sources header.
  final bool compact;

  /// When the evaluator last ran; null = never.
  final DateTime? at;

  /// The current time.
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final when = at;
    final stamp = when == null ? notMeasured : instant(when);
    final value = IconValue(
      Icons.schedule,
      stamp,
      semanticLabel: when == null ? 'Never evaluated' : 'Last evaluated',
      key: const Key('evaluated-at'),
    );
    final mark = isStale(when, now)
        ? StatusMark(
            icon: Icons.warning_amber_rounded,
            semanticLabel:
                'Stale: results are older than '
                '${HealthThresholds.staleAfter.inDays} days',
            tone: AppTone.warning,
          )
        : null;
    if (compact) {
      return Row(
        spacing: AppSpacing.sm,
        children: [
          Flexible(child: value),
          ?mark,
        ],
      );
    }
    return Wrap(
      spacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [value, ?mark],
    );
  }
}
