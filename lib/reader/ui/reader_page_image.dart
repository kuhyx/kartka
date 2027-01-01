import 'dart:typed_data';

import 'package:design_system/design_system.dart';
import 'package:kartka/app/shown_wait_watch.dart';
import 'package:kartka/core/redact.dart';
import 'package:kartka/reader/ui/page_precache.dart';
import 'package:kartka/reader/ui/zoomable_page.dart';
import 'package:material_ui/material_ui.dart';

/// The shape a webtoon page has until its own is known.
const _webtoonAspect = 0.7;

/// One page image, with loading and retryable error states.
class ReaderPageImage extends StatelessWidget {
  /// Shows the image in [bytes] for 1-based [pageNumber].
  const new({
    required this.bytes,
    required this.pageNumber,
    required this.onRetry,
    this.fitWidth = false,
    this.initial,
    this.onHold,
    super.key,
  });

  /// The encoded image, usually from the page cache.
  final Future<Uint8List> bytes;

  /// The page number shown while loading.
  final int pageNumber;

  /// Refetches after an error.
  final VoidCallback onRetry;

  /// Whether to fill the width (webtoon) instead of fitting the viewport.
  final bool fitWidth;

  /// [bytes]' value when it has already arrived: drawn on the first frame,
  /// not after a spinner frame.
  final Uint8List? initial;

  /// Called with the shown image when it is held. A page still loading or
  /// failed has nothing to hold.
  final ValueChanged<Uint8List>? onHold;

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: bytes,
    initialData: initial,
    builder: (context, snap) {
      final error = snap.error;
      if (error != null) return _failed(context, redactUrlQueries('$error'));
      final data = snap.data;
      if (data == null) return _loading(context);
      final hold = onHold;
      final image = Image(
        image: readerPageProvider(
          data,
          readerDecodeWidth(context, zoomed: ZoomScope.of(context)),
        ),
        fit: fitWidth ? BoxFit.fitWidth : BoxFit.contain,
        width: fitWidth ? double.infinity : null,
        gaplessPlayback: true,
        frameBuilder: fitWidth
            ? (context, child, frame, _) =>
                  _UndecodedHeight(decoded: frame != null, child: child)
            : null,
        errorBuilder: (context, e, _) =>
            _failed(context, redactUrlQueries('$e')),
      );
      if (hold == null) return image;
      // The reader holds the keyboard focus for the page: Enter does what a
      // tap does, and the controls have a button for what a hold does.
      return Semantics(
        focusable: true,
        focused: Focus.maybeOf(context)?.hasPrimaryFocus ?? false,
        child: AppTap(
          onTap: null,
          onLongPress: () => hold(data),
          label: 'Page $pageNumber',
          child: image,
        ),
      );
    },
  );

  Widget _placeholder({required Widget child}) => AspectRatio(
    aspectRatio: fitWidth ? _webtoonAspect : 1,
    child: Center(child: child),
  );

  Widget _loading(BuildContext context) => _placeholder(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const ShownWaitWatch(operation: 'reader.page', child: AppProgress()),
        const SizedBox(height: AppSpacing.sm),
        Text('$pageNumber', style: Theme.of(context).textTheme.labelLarge),
      ],
    ),
  );

  Widget _failed(BuildContext context, String message) => _placeholder(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.broken_image_outlined,
            color: Theme.of(context).colorScheme.error,
            semanticLabel: 'Page failed',
          ),
          Text('$pageNumber', style: Theme.of(context).textTheme.labelLarge),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: AppSpacing.sm),
          IconButton(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, semanticLabel: 'Retry'),
            tooltip: 'Retry',
          ),
        ],
      ),
    ),
  );
}

/// Gives a webtoon page the height it had while loading until its image is
/// [decoded]. An undecoded image is 0 high, so a chapter whose pages had all
/// arrived collapsed: the slot after its last page came on screen, and the
/// reader marked the chapter read and went on to the next one (3b341771).
class _UndecodedHeight extends StatefulWidget {
  const new({required this.decoded, required this.child});

  final bool decoded;
  final Widget child;

  @override
  State<_UndecodedHeight> createState() => _UndecodedHeightState();
}

class _UndecodedHeightState extends State<_UndecodedHeight> {
  /// Stays true once set: a decode at another width (zoom) starts over at no
  /// frame while the picture of the last one is still shown.
  bool _drawn = false;

  @override
  Widget build(BuildContext context) {
    _drawn |= widget.decoded;
    return _drawn
        ? widget.child
        : AspectRatio(aspectRatio: _webtoonAspect, child: widget.child);
  }
}
