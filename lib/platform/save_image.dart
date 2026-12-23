/// Saves one image where the user keeps pictures.
///
/// `saveImageFile(name, mime, bytes)` answers the folder it went to:
/// `Pictures/Kartka` (the gallery) on Android, the browser's downloads on
/// web. Throws when the image could not be saved.
library;

export 'io/save_image_channel.dart'
    if (dart.library.js_interop) 'web/save_image_web.dart';
