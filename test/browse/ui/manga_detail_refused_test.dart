import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kartka/app/error_hooks.dart';
import 'package:kartka/browse/browse_scope.dart';
import 'package:kartka/browse/ui/manga_detail_screen.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/diagnostics/upload_rule.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/migration/migrate_button.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/spoken_icon.dart';
import '../fakes.dart';
import 'harness.dart';

const _url = '/m/1';
final _when = DateTime.utc(2026, 12, 29);

/// What the phone's extension host throws when Cloudflare refuses the app.
final _refusal = StateError('atsu.moe blocks this network (Cloudflare)');

/// The manga screen under the app's own messenger, which files every error
/// snackbar as `ui.snackbar` (that entry is what became a ticket).
Future<Harness> _open(
  WidgetTester t,
  FakeSource src, {
  bool saved = true,
}) async {
  t.view.physicalSize = const Size(1200, 2400);
  addTearDown(t.view.resetPhysicalSize);
  final h = Harness(sources: [src]);
  if (saved) {
    await h.library.upsert(
      LibraryEntry(
        key: mangaKeyOf(src.ref.id, _url),
        sourceId: src.ref.id,
        mangaUrl: _url,
        title: 'Stored title',
        addedAt: _when,
        updatedAt: _when,
      ),
    );
  }
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) =>
            MangaDetailScreen(sourceId: src.ref.id, mangaUrl: _url),
      ),
      GoRoute(
        path: migrateRoute,
        builder: (_, s) =>
            Text('migrate:${s.uri.queryParametersAll['key']!.join(',')}'),
      ),
    ],
  );
  await t.pumpWidget(
    BrowseScope(
      deps: h.deps,
      child: MaterialApp.router(
        theme: buildDarkTheme(),
        routerConfig: router,
        builder: (_, child) => ReportingScaffoldMessenger(
          reporter: ErrorReporter.of(h.diagnostics),
          child: child!,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return h;
}

Future<List<DiagnosticEntry>> _refresh(WidgetTester t, Harness h) async {
  await t.tap(spokenIcon('Refresh'));
  await t.pumpAndSettle();
  return (await t.runAsync(h.diagnostics.entries))!;
}

void main() {
  testWidgets('a refresh the site refuses is no error snackbar', (t) async {
    final src = FakeSource('mangadex')..failWith = _refusal;
    final h = await _open(t, src);
    final entries = await _refresh(t, h);
    // The refusal stays in the device log, and only there.
    expect(entries.map((e) => e.kind), ['details.load', 'details.refresh']);
    expect(entries.where(isUploadedEntry), isEmpty);
    // Snackbar and banner both name the site; what was listed stays.
    expect(find.bySemanticsLabel('atsu.moe refuses Kartka'), findsWidgets);
    expect(find.text('atsu.moe'), findsNWidgets(2));
    expect(find.bySemanticsLabel(RegExp('^Refresh failed')), findsNothing);
    expect(find.text('Stored title'), findsOneWidget);
  });

  testWidgets('the banner leads a library manga to Migrate', (t) async {
    final src = FakeSource('mangadex')..failWith = _refusal;
    await _open(t, src);
    expect(find.text('Stored title'), findsOneWidget);
    expect(spokenIcon('atsu.moe refuses Kartka'), findsOneWidget);
    expect(spokenIcon('Retry'), findsOneWidget);
    await t.tap(spokenIcon('Migrate'));
    await t.pumpAndSettle();
    expect(
      find.text('migrate:${mangaKeyOf('mangadex', _url)}'),
      findsOneWidget,
    );
  });

  testWidgets('Retry clears the banner once the site answers', (t) async {
    final src = FakeSource('mangadex')..failWith = _refusal;
    await _open(t, src);
    src.failWith = null;
    await t.tap(spokenIcon('Retry'));
    await t.pumpAndSettle();
    expect(find.text('atsu.moe'), findsNothing);
    expect(find.text('Detail title'), findsOneWidget);
  });

  testWidgets('with nothing stored it names the site, no Migrate', (t) async {
    final src = FakeSource('mangadex')..failWith = _refusal;
    await _open(t, src, saved: false);
    expect(spokenIcon('atsu.moe refuses Kartka'), findsOneWidget);
    expect(find.text('atsu.moe'), findsOneWidget);
    expect(spokenIcon('Retry'), findsOneWidget);
    expect(spokenIcon('Migrate'), findsNothing);
  });

  testWidgets('any other failed refresh is still reported, by its text', (
    t,
  ) async {
    final src = FakeSource('mangadex');
    final h = await _open(t, src);
    src.failWith = StateError('no chapter list in the page');
    final entries = await _refresh(t, h);
    final snackbar = entries.singleWhere((e) => e.kind == 'ui.snackbar');
    expect(
      snackbar.error,
      'Refresh failed: Bad state: no chapter list in the page',
    );
    expect(isUploadedEntry(snackbar), isTrue);
  });
}
