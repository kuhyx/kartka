import 'dart:io';

/// Puts [Directory.systemTemp] in memory where the PC has `/dev/shm`.
///
/// The stores flush every save to the disk, and the engine tests start a real
/// chromium with a fresh profile: on a busy disk the suite sat idle for 30 s.
void useRamTemp() {
  if (Directory(_ram).existsSync()) IOOverrides.global = _RamTemp();
}

const _ram = '/dev/shm';

final class _RamTemp extends IOOverrides {
  @override
  Directory getSystemTempDirectory() => createDirectory(_ram);
}
