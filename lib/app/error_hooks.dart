/// Screen-level error capture: an error snackbar and the screen on top go
/// into the diagnostics log. Uncaught errors and the upload are the shared
/// reporter's (`app_errors.dart`).
library;

import 'package:design_system/design_system.dart';
import 'package:kartka/app/screen_observer.dart';
import 'package:kartka/browse/state/refresh_outcome.dart';
import 'package:kartka/browse/ui/refresh_mark.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/ui/spoken_label.dart';
import 'package:kartka/source_health/ui/health_icons.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps [log]'s route current, so every entry names its screen (a
/// go_router pattern only: ids, URLs and titles never reach the log).
class DiagnosticsRouteObserver implements ScreenObserver {
  /// Reports into [log].
  const new(this.log);

  /// The log stamped with the route.
  final DiagnosticsLog log;

  @override
  void screenChanged(String pattern) => log.route = pattern;
}

/// Words that mark a snackbar as a failure even without the danger hue
/// (`Install failed: ...`, `Refresh failed: ...`, `Browser engine
/// unavailable: ...`, `FooException: ...`).
final _failureText = RegExp(
  r"(exception|error|\bfail(ed|ure)?\b|\bunavailable\b|could ?n[o']?t|"
  r'\bcannot\b|\bunable\b)',
  caseSensitive: false,
);

/// A [ScaffoldMessenger] that reports error snackbars as `ui.snackbar`.
///
/// Mounted once in `MaterialApp.builder`, so it is the nearest messenger of
/// every route and sees every `showSnackBar`, including design_system's
/// `showError` and raw snackbars in screens this layer does not own. A
/// snackbar is an error when it has the danger hue or its text reads as a
/// failure; neutral toasts ("Removed 2 from library") are left alone.
class ReportingScaffoldMessenger extends ScaffoldMessenger {
  /// Reports through [reporter].
  const new({required this.reporter, required super.child, super.key});

  /// Where error snackbars go.
  final ErrorReporter reporter;

  @override
  ScaffoldMessengerState createState() => _ReportingMessengerState();
}

class _ReportingMessengerState extends ScaffoldMessengerState {
  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    final text = _snackText(context, snackBar.content);
    final danger = snackBar.backgroundColor == context.statusColors.danger;
    if (danger || (text != null && _failureText.hasMatch(text))) {
      (widget as ReportingScaffoldMessenger).reporter.report(
        'ui.snackbar',
        text ?? 'error snackbar',
        stack: _callerStack(),
      );
    }
    return super.showSnackBar(
      snackBar,
      snackBarAnimationStyle: snackBarAnimationStyle,
    );
  }
}

/// A snackbar's message: its text, or, for a word-free snackbar (textgate),
/// the spoken label of its glyph; null when it has neither. design_system's
/// `showError` and `showMark` wrap the content in theme builders, which are
/// built here to reach it.
String? _snackText(BuildContext context, Widget content) => switch (content) {
  Text(:final data, :final textSpan) => data ?? textSpan?.toPlainText(),
  Icon(:final semanticLabel) => semanticLabel,
  SpokenLabel(:final semanticLabel) => semanticLabel,
  RefreshMark(:final outcome) => refreshMessage(outcome),
  IconValue(:final semanticLabel, :final value) => '$semanticLabel: $value',
  Builder(:final builder) => _snackText(context, builder(context)),
  IconTheme(:final child) => _snackText(context, child),
  DefaultTextStyle(:final child) => _snackText(context, child),
  _ => null,
};

/// The current stack minus this file's frames, so its first kartka frame is
/// the screen that showed the snackbar.
StackTrace _callerStack() => StackTrace.fromString(
  '${StackTrace.current}'
      .split('\n')
      .where((f) => !f.contains('app/error_hooks.dart'))
      .join('\n'),
);
