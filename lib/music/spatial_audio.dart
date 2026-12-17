// 3D sound: binaural spatial audio for headphones, processed in the native
// audio path (native/spatial.c) with HRTF data from Spatial_Audio_Framework
// (the DSP core of SPARTA, https://github.com/leomccormack/SPARTA).

import 'dart:ffi';
import 'dart:io';

class SpatialAudio {
  SpatialAudio._();

  static final instance = SpatialAudio._();

  /// 3D sound is rendered in the native audio path on macOS and Windows.
  static bool get supported => Platform.isMacOS || Platform.isWindows;

  bool _installed = false;

  /// Hooks the audio path; call before the first track plays.
  void install() {
    if (!supported || _installed) return;
    try {
      _installed = _ypmSpatialInstall() == 1;
    } catch (_) {
      // Native asset missing (tests) or no audio device: 3D sound stays off
    }
  }

  void setEnabled(bool on) {
    if (!supported) return;
    install();
    try {
      _ypmSpatialEnable(on ? 1 : 0);
    } catch (_) {}
  }
}

@Native<Int32 Function()>(
  symbol: 'ypm_spatial_install',
  assetId: 'package:yesplaymusic/qjs',
)
external int _ypmSpatialInstall();

@Native<Void Function(Int32)>(
  symbol: 'ypm_spatial_enable',
  assetId: 'package:yesplaymusic/qjs',
)
external void _ypmSpatialEnable(int on);
