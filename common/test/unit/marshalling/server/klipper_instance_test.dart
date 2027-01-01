/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/data/dto/server/klipper.dart';
import 'package:common/data/dto/server/moonraker_version.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('KlipperInstance.hasWebcamApi', () {
    KlipperInstance instance(String version, {List<String> components = const []}) =>
        KlipperInstance(moonrakerVersion: MoonrakerVersion.fromString(version), components: components);

    test('works since v0.8.0-80', () {
      expect(instance('v0.8.0-80-g1234567').hasWebcamApi, isTrue);
      expect(instance('v0.9.3-12-g1234567').hasWebcamApi, isTrue);
      expect(instance('1.5.2').hasWebcamApi, isTrue);
    });

    test('is not used before v0.8.0-80, even with the webcam component', () {
      expect(instance('v0.8.0-79-g1234567', components: ['webcam']).hasWebcamApi, isFalse);
      expect(instance('v0.7.1-400-g1234567', components: ['webcam']).hasWebcamApi, isFalse);
    });

    test('a Moonraker without a known version goes by its webcam component', () {
      // Moonraker reports "?" if it can not determine its version, e.g. if it was not installed via git
      expect(instance('?', components: ['webcam']).hasWebcamApi, isTrue);
      expect(instance('?', components: ['history']).hasWebcamApi, isFalse);
      expect(instance('?').hasWebcamApi, isFalse);
    });

    test('is read from the server info', () {
      final klipper = KlipperInstance.fromJson(const {
        'klippy_connected': true,
        'klippy_state': 'ready',
        'components': ['database', 'webcam', 'history'],
        'moonraker_version': '?',
      });

      expect(klipper.moonrakerVersion.isFallback, isTrue);
      expect(klipper.hasWebcamComponent, isTrue);
      expect(klipper.hasWebcamApi, isTrue);
    });
  });
}
