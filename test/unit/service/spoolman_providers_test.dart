/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:common/network/json_rpc_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mobileraker_pro/spoolman/dto/get_spool.dart';
import 'package:mobileraker_pro/spoolman/service/spoolman_service.dart';
import 'package:test_support/test_support.dart';

import '../../helpers/fake_spoolman.dart';

// Covers the Spoolman providers of the mobileraker_pro package this app is built with.
void main() {
  final machine = Fixtures.machine();
  final filament = SpoolmanFixtures.filament(10, 'Black');
  final spool = SpoolmanFixtures.spool(1, filament);

  setUpAll(setUpTestLogger);

  group('ActiveSpool', () {
    late _Spoolman service;

    ProviderContainer container({List<String> components = const ['spoolman'], bool connected = true}) {
      final c = ProviderContainer(
        overrides: [
          ...connectedMachineOverrides(
            machine,
            klipper: Fixtures.klipper(components: components),
            clientState: connected ? ClientState.connected : ClientState.disconnected,
          ),
          spoolmanServiceProvider(machine.uuid).overrideWithValue(service),
        ],
      );
      addTearDown(c.dispose);
      c.listen(activeSpoolProvider(machine.uuid), (_, _) {});
      return c;
    }

    setUp(() => service = _Spoolman(spool));
    tearDown(() => service.announced.close());

    test('is the active spool of Moonraker', () async {
      final c = container();

      expect(await c.read(activeSpoolProvider(machine.uuid).future), spool);
    });

    test('is none if Moonraker has no Spoolman, without asking for it', () async {
      final c = container(components: const ['history']);

      expect(await c.read(activeSpoolProvider(machine.uuid).future), isNull);
      expect(service.requests, 0);
    });

    test('is none while the machine is not connected', () async {
      final c = container(connected: false);

      expect(await c.read(activeSpoolProvider(machine.uuid).future), isNull);
      expect(service.requests, 0);
    });

    test('follows the spool Moonraker announces', () async {
      final c = container();
      await c.read(activeSpoolProvider(machine.uuid).future);
      final other = SpoolmanFixtures.spool(2, filament);

      service.announced.add(other);
      await pumpEventQueue();
      expect(c.read(activeSpoolProvider(machine.uuid)).value, other);

      service.announced.add(null);
      await pumpEventQueue();
      expect(c.read(activeSpoolProvider(machine.uuid)).value, isNull);
      expect(c.read(activeSpoolProvider(machine.uuid)).hasValue, isTrue);
    });

    // As widget tests for their fake clock
    testWidgets('reads the spool again every 30 seconds, as a print uses it up', (tester) async {
      final c = container();
      await tester.pump();
      expect(c.read(activeSpoolProvider(machine.uuid)).value?.usedWeight, 250);

      service.active = spool.copyWith(usedWeight: 300, remainingWeight: 700);
      await tester.pump(const Duration(seconds: 29));
      expect(c.read(activeSpoolProvider(machine.uuid)).value?.usedWeight, 250);

      await tester.pump(const Duration(seconds: 2));
      expect(c.read(activeSpoolProvider(machine.uuid)).value?.usedWeight, 300);
      c.dispose();
    });

    testWidgets('keeps the spool if reading it again fails', (tester) async {
      final c = container();
      await tester.pump();

      service.error = Exception('Spoolman not reachable');
      await tester.pump(const Duration(seconds: 31));

      expect(c.read(activeSpoolProvider(machine.uuid)).value, spool);
      expect(c.read(activeSpoolProvider(machine.uuid)).hasError, isFalse);
      c.dispose();
    });
  });

  group('SpoolmanCurrency', () {
    test('is the currency of Spoolman once it is known', () async {
      final c = ProviderContainer(
        overrides: [spoolmanServiceProvider(machine.uuid).overrideWithValue(_Spoolman(null, currency: 'CHF'))],
      );
      addTearDown(c.dispose);
      c.listen(spoolmanCurrencyProvider(machine.uuid), (_, _) {});

      expect(c.read(spoolmanCurrencyProvider(machine.uuid)), SpoolmanCurrency.fallback);
      await pumpEventQueue();
      expect(c.read(spoolmanCurrencyProvider(machine.uuid)), 'CHF');
    });

    test('stays the default if Spoolman does not answer', () async {
      final c = ProviderContainer(
        overrides: [spoolmanServiceProvider(machine.uuid).overrideWithValue(_Spoolman(null))],
      );
      addTearDown(c.dispose);
      c.listen(spoolmanCurrencyProvider(machine.uuid), (_, _) {});

      await pumpEventQueue();
      expect(c.read(spoolmanCurrencyProvider(machine.uuid)), SpoolmanCurrency.fallback);
    });
  });
}

class _Spoolman extends Fake implements SpoolmanService {
  _Spoolman(this.active, {this.currency});

  GetSpool? active;
  final String? currency;
  Object? error;
  int requests = 0;

  /// What Moonraker announces as the active spool.
  final StreamController<GetSpool?> announced = StreamController.broadcast();

  @override
  Stream<GetSpool?> get activeSpoolStream => announced.stream;

  @override
  Future<GetSpool?> getActiveSpool() async {
    requests++;
    if (error != null) throw error!;
    return active;
  }

  @override
  Future<String> getSystemCurrency() async => currency ?? (throw Exception('Spoolman not reachable'));
}
