import 'package:kartka/app/cached_cover.dart';
import 'package:kartka/library/state/library_deps.dart';
import 'package:material_ui/material_ui.dart';

/// A cover image, or a neutral placeholder while loading, on failure, or
/// when there is no url or loader ([CachedCover]: decoded at tile size and
/// drawn at once when the loader's cache has it).
class LibraryCover extends StatelessWidget {
  /// Creates a cover for [url] loaded with [loader].
  const new({required this.url, required this.loader, this.title, super.key});

  /// Cover url.
  final String? url;

  /// Drawn as the cover when no image loads.
  final String? title;

  /// Byte loader (network or offline blob).
  final CoverLoader? loader;

  @override
  Widget build(BuildContext context) =>
      CachedCover(url: url, loader: loader, title: title);
}
