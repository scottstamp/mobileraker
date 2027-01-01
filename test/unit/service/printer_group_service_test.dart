/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:typed_data';

import 'package:common/service/machine_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mobileraker_pro/printer_groups/data/model/printer_group.dart';
import 'package:mobileraker_pro/printer_groups/service/printer_group_service.dart';
import 'package:test_support/test_support.dart';

// Covers the local printer group storage of the mobileraker_pro package this app is built with.
void main() {
  late Box<PrinterGroup> box;
  late ProviderContainer container;

  const voron = PrinterGroup(uuid: 'g-voron', name: 'Voron farm', machineUUIDs: ['m1', 'm2']);
  const bambu = PrinterGroup(uuid: 'g-bambu', name: 'bambu', machineUUIDs: ['m3']);

  setUpAll(setUpTestLogger);

  setUp(() async {
    box = await Hive.openBox<PrinterGroup>(printerGroupsBoxName, bytes: Uint8List(0));
    container = ProviderContainer.test(
      overrides: [
        allMachinesProvider.overrideWith(
          () => FakeAllMachines([Fixtures.machine(uuid: 'm1'), Fixtures.machine(uuid: 'm3', name: 'X1')]),
        ),
      ],
    );
  });

  tearDown(() => box.clear());

  /// The groups the provider currently holds, after pending box events were delivered.
  Future<List<PrinterGroup>> groups() async {
    await pumpEventQueue();
    return container.read(printerGroupsProvider).requireValue;
  }

  PrinterGroupService service() => container.read(printerGroupServiceProvider);

  test('emits the stored groups sorted by name, ignoring case', () async {
    await box.put(voron.uuid, voron);
    await box.put(bambu.uuid, bambu);
    container.listen(printerGroupsProvider, (_, _) {});

    expect(await groups(), [bambu, voron]);
  });

  test('is empty without groups', () async {
    container.listen(printerGroupsProvider, (_, _) {});

    expect(await groups(), isEmpty);
  });

  test('emits again when a group is saved and when it is deleted', () async {
    container.listen(printerGroupsProvider, (_, _) {});
    expect(await groups(), isEmpty);

    await service().save(voron);
    expect(await groups(), [voron]);

    await service().delete(voron);
    expect(await groups(), isEmpty);
  });

  test('saving replaces the group with the same uuid', () async {
    container.listen(printerGroupsProvider, (_, _) {});
    await service().save(voron);

    final renamed = voron.copyWith(name: 'Voron 2.4', machineUUIDs: ['m1']);
    await service().save(renamed);

    expect(await groups(), [renamed]);
    expect(box.length, 1);
  });

  test('initialize removes printers that no longer exist from the groups', () async {
    await box.put(voron.uuid, voron); // m2 was removed from the app
    await box.put(bambu.uuid, bambu);

    service().initialize();
    await pumpEventQueue();

    expect(box.get(voron.uuid)!.machineUUIDs, ['m1']);
    expect(box.get(voron.uuid)!.name, 'Voron farm');
    expect(box.get(bambu.uuid), bambu);
  });

  test('a group keeps existing once all its printers are gone', () async {
    await box.put('g-old', const PrinterGroup(uuid: 'g-old', name: 'Old', machineUUIDs: ['gone']));

    service().initialize();
    await pumpEventQueue();

    expect(box.get('g-old')!.machineUUIDs, isEmpty);
  });
}
