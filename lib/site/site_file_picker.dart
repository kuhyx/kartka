/// Picking on a phone: its browsers cannot choose a folder, so the "folder of
/// images" option takes several pictures and makes one chapter of them.
library;

import 'package:kartka/platform/file_picker.dart';

/// Image types the local import reads.
const imageExtensions = ['jpg', 'jpeg', 'png', 'gif', 'webp'];

/// [FilePicker] whose folder option picks loose images on touch devices.
class SiteFilePicker implements FilePicker {
  /// Wraps [files]; [touch] says whether folders cannot be picked.
  new(this.files, {required this.touch, this.clock = DateTime.now});

  /// The real picker.
  final FilePicker files;

  /// Whether this is a touch device.
  final bool touch;

  /// Names the chapter made of loose images.
  final DateTime Function() clock;

  @override
  Future<List<PickedFile>> pickFiles({
    List<String> extensions = const ['cbz', 'zip'],
    bool multiple = false,
  }) => files.pickFiles(extensions: extensions, multiple: multiple);

  @override
  Future<List<PickedFile>> pickDirectory() async {
    if (!touch) return await files.pickDirectory();
    final picked = await files.pickFiles(
      extensions: imageExtensions,
      multiple: true,
    );
    final at = clock();
    String two(int n) => '$n'.padLeft(2, '0');
    final chapter =
        '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}.${two(at.minute)}.${two(at.second)}';
    return [
      for (final f in picked)
        PickedFile(
          name: f.name,
          relativePath: 'Images/$chapter/${f.name}',
          read: f.read,
        ),
    ];
  }
}
