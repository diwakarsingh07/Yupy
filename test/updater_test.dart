import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/updater.dart';

void main() {
  test('macOS and Windows architectures use compatible independent feeds', () {
    expect(appcastFileName(Abi.macosX64), 'appcast-macos-x64.xml');
    expect(appcastFileName(Abi.macosArm64), 'appcast-macos.xml');
    expect(appcastFileName(Abi.windowsX64), 'appcast-windows.xml');
    expect(appcastFileName(Abi.windowsArm64), 'appcast-windows-arm64.xml');
  });

  // Asset names made by .github/workflows/release.yml.
  final assets = {
    'YesPlayMusic-0.5.0-windows-x64-setup.exe': 'https://example.test/wx.exe',
    'YesPlayMusic-0.5.0-windows-x64-portable.zip':
        'https://example.test/wx.zip',
    'YesPlayMusic-0.5.0-windows-arm64-setup.exe': 'https://example.test/wa.exe',
    'YesPlayMusic-0.5.0-windows-arm64-portable.zip':
        'https://example.test/wa.zip',
    'YesPlayMusic-0.5.0-macos.zip': 'https://example.test/m.zip',
    'YesPlayMusic-0.5.0-macos-x64.zip': 'https://example.test/mx.zip',
    'YesPlayMusic-0.5.0-macos.dmg': 'https://example.test/m.dmg',
    'YesPlayMusic-0.5.0-macos-x64.dmg': 'https://example.test/mx.dmg',
    'YesPlayMusic-0.5.0-linux-x64.tar.gz': 'https://example.test/lx.tar.gz',
    'YesPlayMusic-0.5.0-linux-arm64.tar.gz': 'https://example.test/la.tar.gz',
    'appcast-windows.xml': 'https://example.test/appcast.xml',
    'latest.yml': 'https://example.test/latest.yml',
  };

  test('Windows picks the setup installer for its own architecture', () {
    expect(Updater.pickAsset(assets, os: 'windows', arch: 'x64'), (
      'YesPlayMusic-0.5.0-windows-x64-setup.exe',
      'https://example.test/wx.exe',
    ));
    expect(Updater.pickAsset(assets, os: 'windows', arch: 'arm64'), (
      'YesPlayMusic-0.5.0-windows-arm64-setup.exe',
      'https://example.test/wa.exe',
    ));
  });

  test('Windows falls back to the portable zip of the same architecture', () {
    final zipOnly = {...assets}
      ..remove('YesPlayMusic-0.5.0-windows-x64-setup.exe');
    expect(Updater.pickAsset(zipOnly, os: 'windows', arch: 'x64'), (
      'YesPlayMusic-0.5.0-windows-x64-portable.zip',
      'https://example.test/wx.zip',
    ));
  });

  test('Windows never picks a package for another architecture', () {
    final x64Only = {
      'YesPlayMusic-0.5.0-windows-x64-setup.exe': 'https://example.test/wx.exe',
      'YesPlayMusic-0.5.0-windows-x64-portable.zip':
          'https://example.test/wx.zip',
    };
    expect(Updater.pickAsset(x64Only, os: 'windows', arch: 'arm64'), isNull);
  });

  test('macOS picks the disk image for its own architecture', () {
    expect(Updater.pickAsset(assets, os: 'macos', arch: 'arm64'), (
      'YesPlayMusic-0.5.0-macos.dmg',
      'https://example.test/m.dmg',
    ));
    expect(Updater.pickAsset(assets, os: 'macos', arch: 'x64'), (
      'YesPlayMusic-0.5.0-macos-x64.dmg',
      'https://example.test/mx.dmg',
    ));
  });

  test('Linux picks the archive for its own architecture', () {
    expect(Updater.pickAsset(assets, os: 'linux', arch: 'x64'), (
      'YesPlayMusic-0.5.0-linux-x64.tar.gz',
      'https://example.test/lx.tar.gz',
    ));
    expect(Updater.pickAsset(assets, os: 'linux', arch: 'arm64'), (
      'YesPlayMusic-0.5.0-linux-arm64.tar.gz',
      'https://example.test/la.tar.gz',
    ));
  });

  test('no matching package returns null', () {
    expect(
      Updater.pickAsset(
        {'appcast-windows.xml': 'x'},
        os: 'windows',
        arch: 'x64',
      ),
      isNull,
    );
  });
}
