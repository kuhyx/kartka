import 'package:flutter/services.dart';
import 'package:kartka/platform/extension_runtime.dart';

/// [ExtensionRuntime] over the `kartka/ext` method channel (MainActivity).
class ChannelExtensionRuntime implements ExtensionRuntime {
  /// Talks to [channel]; the default is the app's.
  const new({this.channel = const MethodChannel('kartka/ext')});

  /// The host channel.
  final MethodChannel channel;

  @override
  Future<Object?> invoke(
    String method, [
    Map<String, Object?> args = const {},
  ]) async {
    try {
      return await channel.invokeMethod<Object?>(
        method,
        isBackgroundCall
            ? {...args, 'background': true}
            : isAheadCall
            ? {...args, 'ahead': true, if (isAheadKept) 'keep': true}
            // The auto migration's searches (runAsQuiet) went as shown
            // calls: the pace gate let them all through, and a tapped
            // chapter's page list waited 4.6 s behind them in MangaFire's
            // limiter (4737fcec, 971debc8). A look-ahead waits for shown
            // calls; kept, as leaving the reader must not fail a search.
            : isQuietCall
            ? {...args, 'ahead': true, 'keep': true}
            : args,
      );
    } on PlatformException catch (e) {
      if (e.code == 'cancelled') throw const ExtensionCallCancelled();
      throw ExtensionRuntimeException(e.message ?? e.code);
    }
  }

  @override
  Future<void> cancelBackground() => invoke('cancelBackground');

  @override
  Future<void> cancelAhead() => invoke('cancelAhead');

  @override
  Future<void> touch() => invoke('touch');

  @override
  Future<Uint8List> image(
    String sourceId, {
    required int index,
    required String url,
    String? imageUrl,
  }) async =>
      (await invoke('image', {
            'id': sourceId,
            'index': index,
            'url': url,
            'imageUrl': imageUrl,
          }))!
          as Uint8List;
}
