import 'package:media_kit/media_kit.dart';

import 'native_property_writer.dart';

/// Shared mobile (Android / iOS) video/audio defaults.
class MobileVideoQuality {
  static const String androidAudioOutput = 'audiotrack,opensles';

  static const Map<String, String> androidBaseProperties = <String, String>{
    'audio-buffer': '0.3',
    'audio-resample-cutoff': '0.96',
    'scale': 'bilinear',
    'cscale': 'bilinear',
    'dscale': 'bilinear',
    'correct-downscaling': 'no',
    'linear-downscaling': 'no',
    'dither': 'no',
    'dither-depth': 'no',
    'sigmoid-upscaling': 'no',
    'hdr-compute-peak': 'no',
    'fbo-format': 'rgba8',
    'deband': 'no',
  };

  static const Map<String, String> baseProperties = <String, String>{
    'audio-buffer': '0.3',
    'audio-resample-cutoff': '0.96',
    'scale': 'spline36',
    'cscale': 'spline36',
    'dscale': 'mitchell',
    'correct-downscaling': 'yes',
    'linear-downscaling': 'yes',
    'dither-depth': 'auto',
    'tone-mapping': 'bt.2446a',
    'deband': 'no',
  };

  /// Complete mobile baseline for [isAndroid]; a single map so the whole set can
  /// be written in one pass instead of 15 sequential awaits.
  static Map<String, String> basePropertiesFor({required bool isAndroid}) {
    final properties = Map<String, String>.of(
      isAndroid ? androidBaseProperties : baseProperties,
    );
    if (isAndroid) properties['ao'] = androidAudioOutput;
    return properties;
  }

  /// Applies the shared mobile video/audio baseline to [native].
  static Future<void> applyBaseProperties(
    NativePlayer native, {
    bool isAndroid = false,
  }) async {
    await writeNativeProperties(
      native,
      basePropertiesFor(isAndroid: isAndroid),
    );
  }
}
