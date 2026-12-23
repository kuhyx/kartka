/// Background work on the web, which has no isolates.
library;

/// `work(input)`, on the only thread there is.
Future<R> inBackground<I, R>(R Function(I) work, I input) async => work(input);
