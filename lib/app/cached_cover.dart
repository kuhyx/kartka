import 'dart:async';
import 'dart:typed_data';

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';

/// Loads cover bytes for a url (normally `CoverCache.get`).
typedef CoverBytes = Future<Uint8List> Function(String url);

/// A manga cover, or a neutral placeholder while loading, on failure, or
/// when there is no url or loader. Shared by the Library and Browse grids.
///
/// A loader that answers synchronously (a `CoverCache` memory hit) draws
/// the cover on the first frame: a remounted tile never flashes the
/// placeholder. A failed load is tried again while the tile is shown, and
/// [title] stands in for an image that does not come. The cover is decoded
/// at the tile's width in device pixels (rounded up to [widthBucket]), not
/// at the image's full size.
class CachedCover extends StatefulWidget {
  /// A cover for [url] loaded with [loader].
  const new({required this.url, required this.loader, this.title, super.key});

  /// Cover url.
  final String? url;

  /// Byte loader.
  final CoverBytes? loader;

  /// Drawn as the cover when no image loads; null draws the icon.
  final String? title;

  /// Waits before a failed load is tried again.
  static const retries = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(minutes: 1),
    Duration(minutes: 3),
  ];

  /// Decode widths are multiples of this, so a small layout change reuses
  /// the decoded image.
  static const widthBucket = 64;

  @override
  State<CachedCover> createState() => _CachedCoverState();
}

class _CachedCoverState extends State<CachedCover> {
  Uint8List? _bytes;
  int _request = 0;
  int _tries = 0;
  bool _failed = false;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(CachedCover old) {
    super.didUpdateWidget(old);
    if (old.url == widget.url && old.loader == widget.loader) return;
    _bytes = null;
    _failed = false;
    _tries = 0;
    _resolve();
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  void _resolve() {
    final id = ++_request;
    _retry?.cancel();
    final url = widget.url;
    final loader = widget.loader;
    if (loader == null) return;
    if (url == null) {
      _failed = true;
      return;
    }
    var sync = true;
    loader(url)
        .then<void>(
          (bytes) {
            if (id != _request) return;
            if (sync) {
              _bytes = bytes; // Synchronous hit: this frame draws it.
            } else if (mounted) {
              setState(() => _bytes = bytes);
            }
          },
          onError: (Object _) {
            if (id != _request || !mounted) return;
            setState(() => _failed = true);
            if (_tries >= CachedCover.retries.length) return;
            _retry = Timer(
              CachedCover.retries[_tries++],
              () => setState(_resolve),
            );
          },
        )
        .ignore();
    sync = false;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bytes = _bytes;
    final title = _failed || bytes != null ? widget.title : null;
    final placeholder = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: title == null
            ? Icon(Icons.menu_book_outlined, color: scheme.onSurfaceVariant)
            : _TitleCover(title),
      ),
    );
    if (bytes == null) return placeholder;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, box) => Image(
        image: ResizeImage.resizeIfNeeded(
          _decodeWidth(box.maxWidth * dpr),
          null,
          MemoryImage(bytes),
        ),
        fit: BoxFit.cover,
        // Decoded at tile size, so the slower filter would show no difference.
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }

  /// [pixels] rounded up to the bucket; null (full size) when unbounded.
  static int? _decodeWidth(double pixels) {
    if (!pixels.isFinite || pixels <= 0) return null;
    const b = CachedCover.widthBucket;
    return (pixels / b).ceil() * b;
  }
}

/// [title] in place of a cover image; the tile's own label is the spoken one.
class _TitleCover extends StatelessWidget {
  const new(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Text(
        title,
        maxLines: 6,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleMedium,
      ),
    ),
  );
}
