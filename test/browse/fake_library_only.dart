import 'package:kartka/core/source/library_only.dart';

import 'fakes.dart';

/// A source that only opens library entries.
class FakeLibraryOnly extends FakeSource implements LibraryOnly {
  new(super.id, {super.name});
}
