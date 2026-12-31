/// Turns a Japanese page into the same page lettered in English.
///
/// `translatePage(bytes)` answers the new picture and stores nothing. Throws a
/// [TranslateRefusal] for what is not a fault. The work is done by mangatl
/// (~/src/mangatl, `POST /api/letter` on 127.0.0.1:8781), which starts for a
/// page and ends by itself. It letters bubbles only: text drawn outside them
/// stays Japanese. Two ways lead to it:
///
/// - the desktop app: `POST /translate` of its wrapper
///   (`desktop/lib/src/translate_route.dart`);
/// - the phone: the sealed relay to `kartka-phone-bridge`, a user service on
///   the PC that `scripts/deploy.sh` installs. It passes on `/api/letter` and
///   nothing else, and uses the sync account's own sign-in and passphrase.
library;

import 'package:kartka/platform/translate_refusal.dart';

export 'package:kartka/platform/translate_refusal.dart';

export 'io/translate_page_relay.dart'
    if (dart.library.js_interop) 'web/translate_page_web.dart';
