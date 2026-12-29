import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:kartka/app/shown_wait_watch.dart';
import 'package:kartka/browse/browse_scope.dart';
import 'package:kartka/browse/state/manga_detail_controller.dart';
import 'package:kartka/browse/state/refresh_outcome.dart';
import 'package:kartka/browse/ui/challenge_prompt.dart';
import 'package:kartka/core/redact.dart';
import 'package:kartka/core/source/challenge.dart';
import 'package:kartka/core/source/manga_gone_error.dart';
import 'package:kartka/core/ui/spoken_label.dart';
import 'package:kartka/migration/migrate_button.dart';
import 'package:material_ui/material_ui.dart';

/// The detail screen before details exist: a spinner while loading, else
/// the failure (a challenge prompt, "Source unavailable", the site that
/// refuses the app, or the redacted error) with Retry. Over shown (stored)
/// details, [staleBanner] instead.
class DetailStatus extends StatelessWidget {
  /// Creates the status view of [controller].
  const new(this.controller, {super.key});

  /// Detail state (its [MangaDetailController.error]).
  final MangaDetailController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final error = c.error;
    if (error == null) {
      return const ShownWaitWatch.centered('details.load');
    }
    final retry = _retry(c);
    if (error case final ChallengeRequired challenge) {
      return Center(
        child: ChallengePrompt(challenge, onRetry: () => unawaited(c.load())),
      );
    }
    if (error is SourceUnavailable || error is MangaGoneError) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [_unavailable(c), retry],
      );
    }
    if (refusingSite(error) case final site?) {
      return Center(child: _Refused(c, site));
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, semanticLabel: 'Could not load'),
          Text(redactUrlQueries('$error'), textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.sm),
          retry,
        ],
      ),
    );
  }
}

/// Above stored (stale) content: the failures the user can act on, which
/// would otherwise hide behind the saved data. Null for any other state;
/// other refresh errors are reported by the refresh snackbar.
Widget? staleBanner(MangaDetailController c) => switch (c.error) {
  final ChallengeRequired challenge => Padding(
    padding: const EdgeInsets.all(AppSpacing.md),
    child: ChallengePrompt(challenge, onRetry: () => unawaited(c.load())),
  ),
  SourceUnavailable() ||
  MangaGoneError() => Column(children: [_unavailable(c), _retry(c)]),
  final error? => switch (refusingSite(error)) {
    final site? => _Refused(c, site),
    null => null,
  },
  null => null,
};

Widget _retry(MangaDetailController c) => IconButton(
  onPressed: () => unawaited(c.load()),
  icon: const Icon(Icons.refresh, semanticLabel: 'Retry'),
  tooltip: 'Retry',
);

/// The source id is data (which plugin to install), so it stays painted.
/// A manga the source no longer has gets its own mark: the source is fine.
Widget _unavailable(MangaDetailController c) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    if (c.error is MangaGoneError)
      const EmptyMark(icon: Icons.link_off, semanticLabel: 'Not on the server')
    else
      const EmptyMark(
        icon: Icons.cloud_off_outlined,
        semanticLabel: 'Source unavailable',
      ),
    Text(c.sourceId),
  ],
);

/// [site] refuses the app: its name (data, so painted), Retry, and the way
/// out for a library manga, [MigrateButton].
class _Refused extends StatelessWidget {
  const new(this.controller, this.site);

  final MangaDetailController controller;
  final String site;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      EmptyMark(icon: Icons.block, semanticLabel: refusalMessage(site)),
      Text(site),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _retry(controller),
          MigrateButton(
            library: BrowseScope.of(context).library,
            mangaKey: controller.key,
          ),
        ],
      ),
    ],
  );
}
