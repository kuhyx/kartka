import 'dart:async';

import 'helpers/ram_temp_stub.dart'
    if (dart.library.io) 'helpers/ram_temp_io.dart';

/// Keeps the temporary files of the tests in memory.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  useRamTemp();
  await testMain();
}
