import 'package:media_kit/media_kit.dart';

/// Writes a batch of libmpv properties in a single initialization pass.
///
/// The Android startup path used to await 20–30 individual [NativePlayer.setProperty]
/// calls before `open`, each of which yields to the event loop and re-checks
/// player/video-controller initialization. [NativePlayer.setProperties] performs
/// the same writes after a single check, so the pre-open window no longer pays one
/// microtask round-trip per property.
///
/// Custom or test [NativePlayer] implementations that only expose
/// [NativePlayer.setProperty] fall back to the sequential path, so behaviour is
/// identical when batching is unavailable.
Future<void> writeNativeProperties(
  NativePlayer native,
  Map<String, String> properties, {
  bool waitForInitialization = true,
}) async {
  if (properties.isEmpty) return;
  try {
    await native.setProperties(
      properties,
      waitForInitialization: waitForInitialization,
    );
    return;
  } on NoSuchMethodError {
    // Fall through to the per-property path.
  } on UnimplementedError {
    // Fall through to the per-property path.
  }
  for (final entry in properties.entries) {
    await native.setProperty(
      entry.key,
      entry.value,
      waitForInitialization: waitForInitialization,
    );
  }
}
