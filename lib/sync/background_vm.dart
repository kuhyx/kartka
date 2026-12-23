/// Background work where there are isolates (Android, command line).
library;

import 'dart:isolate';

/// `work(input)` in an isolate of its own.
Future<R> inBackground<I, R>(R Function(I) work, I input) =>
    Isolate.run(() => work(input));
