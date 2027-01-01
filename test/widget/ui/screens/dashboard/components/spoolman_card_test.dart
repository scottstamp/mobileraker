/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/service/ui/pro_sheet_type.dart';
import 'package:mobileraker_pro/spoolman/dto/get_spool.dart';
import 'package:mobileraker_pro/spoolman/service/spoolman_service.dart';
import 'package:mobileraker_pro/spoolman/ui/select_spoolman_sheet.dart';
import 'package:mobileraker_pro/spoolman/ui/spoolman_card.dart';
import 'package:test_support/test_support.dart';

import '../../../../../helpers/fake_spoolman.dart';

// Covers the Spoolman card of the mobileraker_pro package this app is built with.
void main() {
  setUpWidgetTests();

  final machine = Fixtures.machine();
  final prusa = SpoolmanFixtures.vendor(1, 'Prusament');
  final spool = SpoolmanFixtures.spool(7, SpoolmanFixtures.filament(10, 'Galaxy Black', vendor: prusa), location: 'AFC');

  late FakeBottomSheetService sheets;

  Future<void> pumpCard(
    WidgetTester tester, {
    GetSpool? active,
    List<String> components = const ['spoolman'],
    Object? error,
  }) async {
    sheets = FakeBottomSheetService();
    await tester.pumpApp(
      SingleChildScrollView(child: SpoolmanCard(machineUUID: machine.uuid)),
      overrides: [
        ...uiServiceOverrides(bottomSheets: sheets),
        ...connectedMachineOverrides(machine, klipper: Fixtures.klipper(components: components)),
        if (error == null)
          ...spoolmanOverrides(machine.uuid, FakeSpoolmanService(), activeSpool: active)
        else
          activeSpoolProvider(machine.uuid).overrideWith(() => _FailingActiveSpool(error)),
      ],
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows the active spool', (tester) async {
    await pumpCard(tester, active: spool);

    expect(find.text('Spoolman'), findsOneWidget);
    expect(find.text('#7 Galaxy Black', findRichText: true), findsOneWidget);
    expect(find.text('Prusament – PLA · AFC'), findsOneWidget);
    expect(find.text('750 g left'), findsOneWidget);
    expect(find.text('of 1 kg'), findsOneWidget);
    expect(find.text('Used: 250 g'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.75);
    await tester.unmountApp();
  });

  testWidgets('says so without an active spool', (tester) async {
    await pumpCard(tester);

    expect(find.textContaining('No spool selected.'), findsOneWidget);
    expect(find.byType(SpoolTile), findsNothing);
    await tester.unmountApp();
  });

  testWidgets('is hidden if Moonraker has no Spoolman', (tester) async {
    await pumpCard(tester, active: spool, components: const ['history']);

    expect(find.byType(Card), findsNothing);
    await tester.unmountApp();
  });

  testWidgets('the button opens the spools to pick from', (tester) async {
    await pumpCard(tester);

    await tester.tap(find.text('Select Spool'));
    await tester.pumpAndSettle();

    expect(sheets.shown.single.type, ProSheetType.selectSpoolman);
    expect(sheets.shown.single.data, machine.uuid);
    await tester.unmountApp();
  });

  testWidgets('the active spool opens the spools to pick from', (tester) async {
    await pumpCard(tester, active: spool);

    await tester.tap(find.byType(SpoolTile));
    await tester.pumpAndSettle();

    expect(sheets.shown.single.type, ProSheetType.selectSpoolman);
    await tester.unmountApp();
  });

  testWidgets('shows why the active spool could not be read', (tester) async {
    await pumpCard(tester, error: Exception('Spoolman not reachable'));

    expect(find.text('Error fetching Spoolman data'), findsOneWidget);
    expect(find.textContaining('Spoolman not reachable'), findsOneWidget);
    await tester.unmountApp();
  });

  testWidgets('the preview shows a spool without a machine', (tester) async {
    await tester.pumpApp(SingleChildScrollView(child: SpoolmanCard.preview()));
    await tester.pumpAndSettle();

    expect(find.byType(SpoolTile), findsOneWidget);
    expect(find.text('Select Spool'), findsOneWidget);
    await tester.unmountApp();
  });
}

class _FailingActiveSpool extends ActiveSpool {
  _FailingActiveSpool(this.error);

  final Object error;

  @override
  Stream<GetSpool?> build(String machineUUID) => Stream.error(error);
}
