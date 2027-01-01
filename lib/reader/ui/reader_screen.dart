import 'dart:async';
import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:kartka/app/shown_wait_watch.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/redact.dart';
import 'package:kartka/reader/logic/chapter_strip.dart';
import 'package:kartka/reader/logic/page_file.dart';
import 'package:kartka/reader/logic/reader_keys.dart';
import 'package:kartka/reader/logic/tap_zones.dart';
import 'package:kartka/reader/platform/reader_system.dart';
import 'package:kartka/reader/state/english_pages.dart';
import 'package:kartka/reader/state/reader_deps.dart';
import 'package:kartka/reader/state/reader_session.dart';
import 'package:kartka/reader/ui/chapter_transition.dart';
import 'package:kartka/reader/ui/page_precache.dart';
import 'package:kartka/reader/ui/page_sheet.dart';
import 'package:kartka/reader/ui/paged_reader_view.dart';
import 'package:kartka/reader/ui/precache_queue.dart';
import 'package:kartka/reader/ui/reader_controls.dart';
import 'package:kartka/reader/ui/reader_page_image.dart';
import 'package:kartka/reader/ui/reader_settings_panel.dart';
import 'package:kartka/reader/ui/reader_view_controller.dart';
import 'package:kartka/reader/ui/webtoon_reader_view.dart';
import 'package:material_ui/material_ui.dart';

part 'reader_screen_body.dart';

/// Opens [chapter] of the same manga in place of this reader, on its last
/// page when [atEnd] (going back from the chapter after it).
typedef OpenChapter = void Function(ChapterInfo chapter, {bool atEnd});

/// The reader for one chapter (route `/read/:sourceId/:mangaUrl/:chapterUrl`).
class ReaderScreen extends StatefulWidget {
  /// Reads [chapterUrl] of [mangaUrl] from [sourceId].
  const new({
    required this.sourceId,
    required this.mangaUrl,
    required this.chapterUrl,
    required this.deps,
    required this.system,
    required this.onOpenChapter,
    required this.onExit,
    this.startAtEnd = false,
    super.key,
  });

  /// Source id from the route.
  final String sourceId;

  /// Manga URL from the route.
  final String mangaUrl;

  /// Chapter URL from the route.
  final String chapterUrl;

  /// Repositories, source lookup and image loading.
  final ReaderDeps deps;

  /// Wake lock and fullscreen.
  final ReaderSystem system;

  /// Replaces this reader with the given chapter of the same manga.
  final OpenChapter onOpenChapter;

  /// Whether to open on the chapter's last page.
  final bool startAtEnd;

  /// Leaves the reader.
  final VoidCallback onExit;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  final _view = ReaderViewController();
  final _english = EnglishPages();
  late ReaderSession _session;
  bool _menu = false;
  bool _fullscreen = false;
  int? _shownSegment;
  bool _leaving = false;
  int? _precacheAt;
  int? _precacheWidth;
  late final _precache = PrecacheQueue(
    decode: (provider) async {
      if (mounted) await widget.deps.precache(provider, context);
    },
  );

  @override
  void initState() {
    super.initState();
    _session = _open();
    _english.addListener(() => setState(() {}));
    unawaited(widget.system.keepAwake(on: true));
  }

  /// A session; [fresh] (Retry) asks the source even when it is marked.
  ReaderSession _open({bool fresh = false}) {
    final s = ReaderSession(
      fresh: fresh,
      sourceId: widget.sourceId,
      mangaUrl: widget.mangaUrl,
      chapterUrl: widget.chapterUrl,
      deps: widget.deps,
      startAtEnd: widget.startAtEnd,
    )..addListener(_changed);
    unawaited(s.open());
    return s;
  }

  void _changed() {
    final s = _session;
    // Read from another source from here on: its note is new.
    if (s.phase == ReaderPhase.loading) _shownSegment = null;
    if (s.phase == ReaderPhase.ready && s.segment != _shownSegment) {
      final opened = _shownSegment == null;
      _shownSegment = s.segment;
      if (s.note case final note?) {
        _say(note);
      } else if (!opened) {
        // The note was about the chapter just left.
        ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
      }
    }
    setState(() {});
    _precacheAround();
  }

  /// Says that the pages are of another part than the chapter asked for.
  /// Moving into a chapter as such says nothing.
  void _say(String note) => showToast(
    context,
    note,
    // A toast with a button stays long enough to be read.
    action: (label: 'Close', onPressed: () {}),
  );

  void _retryOpen() {
    _session.dispose();
    _shownSegment = null;
    setState(() => _session = _open(fresh: true));
  }

  /// Reports the view's item; the leading edge opens the previous chapter
  /// at its last page, mirroring the forward swipe into the next one.
  void _onItem(int item) {
    final s = _session..onItem(item);
    final previous = s.previousChapter;
    if (previous == null || _leaving) return;
    if (s.strip.slotAt(item).isPreviousChapter) {
      _leaving = true;
      widget.onOpenChapter(previous, atEnd: true);
    }
  }

  @override
  void dispose() {
    _precache.cancel();
    _english.dispose();
    _session.dispose();
    unawaited(widget.system.keepAwake(on: false));
    if (_fullscreen) unawaited(widget.system.setFullscreen(on: false));
    super.dispose();
  }

  void _toggleFullscreen() {
    // Prefer the platform's answer: the browser leaves fullscreen on its own
    // Esc, which would otherwise leave this flag stale.
    _fullscreen = !(widget.system.isFullscreen ?? _fullscreen);
    unawaited(widget.system.setFullscreen(on: _fullscreen));
  }

  void _openChapter(ChapterInfo chapter) => widget.onOpenChapter(chapter);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final intent = intentForKey(
      event.logicalKey,
      mode: _session.mode,
      shift: HardwareKeyboard.instance.isShiftPressed,
    );
    switch (intent) {
      case null:
        return KeyEventResult.ignored;
      case ReaderIntent.next:
        _view.step(1);
      case ReaderIntent.previous:
        _view.step(-1);
      case ReaderIntent.toggleFullscreen:
        if (event is KeyDownEvent) _toggleFullscreen();
      case ReaderIntent.back:
        if (event is KeyDownEvent) widget.onExit();
      case ReaderIntent.menu:
        // Enter on a focused button presses that button.
        if (event.logicalKey == LogicalKeyboardKey.enter &&
            !node.hasPrimaryFocus) {
          return KeyEventResult.ignored;
        }
        if (event is KeyDownEvent) setState(() => _menu = !_menu);
    }
    return KeyEventResult.handled;
  }

  void _onTap(Offset position, Size size) {
    final s = _session;
    switch (resolveTap(
      layout: s.settings.tapLayout,
      position: position,
      size: size,
      mode: s.mode,
      invert: s.settings.invertTaps,
    )) {
      case TapAction.next:
        _view.step(1);
      case TapAction.previous:
        _view.step(-1);
      case TapAction.menu:
        setState(() => _menu = !_menu);
    }
  }

  Future<void> _showSettings() => showModalBottomSheet<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: _session,
      builder: (context, _) => ReaderSettingsPanel(
        settings: _session.settings,
        onChanged: _session.updateSettings,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: switch (_session.phase) {
        // Retry is a tapped probe of a source that just failed (a WebView
        // one takes 20 s every time, 971debc8): a button's spinner, not a
        // reported wait.
        // A source that took 20 s over a page list that then came is the
        // same: its own wait, shown again (971debc8).
        ReaderPhase.loading when _session.fresh || _session.slowSource =>
          const Center(child: AppProgress()),
        ReaderPhase.loading => const ShownWaitWatch.centered('reader.open'),
        ReaderPhase.failed => _failed(context),
        ReaderPhase.ready => Stack(
          children: [
            Positioned.fill(child: _reader()),
            if (_english.busy) const TranslatingBar(),
            if (_menu) Positioned.fill(child: _controls()),
          ],
        ),
      },
    ),
  );
}
