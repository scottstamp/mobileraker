/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/service/ui/dialog_service_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/service/ui/pro_dialog_type.dart';
import 'package:mobileraker_pro/spoolman/dto/get_spool.dart';
import 'package:mobileraker_pro/spoolman/ui/adjust_spool_filament_dialog.dart';
import 'package:test_support/test_support.dart';

import '../../../helpers/fake_spoolman.dart';

// Covers the adjust dialog of the mobileraker_pro package this app is built with.
void main() {
  setUpWidgetTests();

  final machine = Fixtures.machine();
  final filament = SpoolmanFixtures.filament(10, 'Black');
  // 750 g of 1000 g left
  final spool = SpoolmanFixtures.spool(1, filament);

  late List<DialogResponse> responses;

  Future<void> pumpDialog(WidgetTester tester, GetSpool spool) async {
    responses = [];
    await tester.pumpApp(
      AdjustSpoolFilamentDialog(
        request: DialogRequest(
          type: ProDialogType.consumeSpool,
          data: AdjustSpoolFilamentArgs(machineUUID: machine.uuid, spool: spool),
        ),
        completer: responses.add,
      ),
    );
    await tester.pumpAndSettle();
  }

  FilledButton submitButton(WidgetTester tester) =>
      tester.widget(find.ancestor(of: find.text('Adjust'), matching: find.bySubtype<FilledButton>()));

  Future<void> submit(WidgetTester tester, String amount) async {
    await tester.enterText(find.byType(TextField), amount);
    await tester.pump();
    await tester.tap(find.text('Adjust'));
    await tester.pump();
  }

  testWidgets('a used weight is confirmed in gram', (tester) async {
    await pumpDialog(tester, spool);

    expect(find.text('Adjust Spool Filament'), findsOneWidget);
    expect(find.text('750 g left'), findsOneWidget);
    await submit(tester, '12,5');

    expect(responses.single.confirmed, isTrue);
    expect(responses.single.data, (12.5, 'g'));
    await tester.unmountApp();
  });

  testWidgets('a negative amount gives filament back', (tester) async {
    await pumpDialog(tester, spool);

    await submit(tester, '-40');

    expect(responses.single.data, (-40.0, 'g'));
    await tester.unmountApp();
  });

  testWidgets('a used length is confirmed in millimeter', (tester) async {
    await pumpDialog(tester, spool);

    await tester.tap(find.text('Length'));
    await tester.pump();
    await submit(tester, '1500');

    expect(responses.single.data, (1500.0, 'mm'));
    await tester.unmountApp();
  });

  testWidgets('nothing can be confirmed without an amount', (tester) async {
    await pumpDialog(tester, spool);
    expect(submitButton(tester).enabled, isFalse);

    for (final amount in ['0', '-', 'abc']) {
      await tester.enterText(find.byType(TextField), amount);
      await tester.pump();
      expect(submitButton(tester).enabled, isFalse, reason: amount);
    }
    expect(responses, isEmpty);
    await tester.unmountApp();
  });

  testWidgets('cancel aborts', (tester) async {
    await pumpDialog(tester, spool);

    await tester.tap(find.text('Cancel'));

    expect(responses.single.confirmed, isFalse);
    await tester.unmountApp();
  });

  group('measured', () {
    Future<void> pumpMeasured(WidgetTester tester, GetSpool spool) async {
      await pumpDialog(tester, spool);
      await tester.tap(find.text('Measured'));
      await tester.pump();
    }

    testWidgets('a gross weight is confirmed as measured, with what Spoolman makes of it', (tester) async {
      await pumpMeasured(tester, spool.copyWith(spoolWeight: 200));

      await tester.enterText(find.byType(TextField), '650');
      await tester.pump();
      expect(find.textContaining('Empty spool: 200 g (from the spool)'), findsOneWidget);
      expect(find.textContaining('≈ 450 g filament left'), findsOneWidget);

      await tester.tap(find.text('Adjust'));
      expect(responses.single.data, (650.0, AdjustSpoolFilamentDialog.measuredUnit));
      await tester.unmountApp();
    });

    testWidgets('the empty spool weight falls back to the filament, then the manufacturer', (tester) async {
      await pumpMeasured(tester, spool.copyWith(filament: filament.copyWith(spoolWeight: 180)));
      expect(find.textContaining('Empty spool: 180 g (from the filament)'), findsOneWidget);
      await tester.unmountApp();

      final vendor = SpoolmanFixtures.vendor(1, 'Prusament').copyWith(spoolWeight: 170);
      await pumpMeasured(tester, spool.copyWith(filament: filament.copyWith(vendor: vendor)));
      expect(find.textContaining('Empty spool: 170 g (from the manufacturer)'), findsOneWidget);
      await tester.unmountApp();
    });

    testWidgets('a weight of zero or less is refused', (tester) async {
      await pumpMeasured(tester, spool.copyWith(spoolWeight: 200));

      await tester.enterText(find.byType(TextField), '0');
      await tester.pump();

      expect(find.text('Enter a weight greater than 0'), findsOneWidget);
      expect(submitButton(tester).enabled, isFalse);
      await tester.unmountApp();
    });

    testWidgets('without an empty spool weight there is nothing to measure against', (tester) async {
      await pumpMeasured(tester, spool);

      expect(find.textContaining('No empty spool weight is set'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(submitButton(tester).enabled, isFalse);
      await tester.unmountApp();
    });

    testWidgets('without a filament weight there is nothing to measure against', (tester) async {
      await pumpMeasured(tester, spool.copyWith(spoolWeight: 200, filament: filament.copyWith(weight: null)));

      expect(find.textContaining('Neither the spool nor its filament has a filament weight'), findsOneWidget);
      expect(submitButton(tester).enabled, isFalse);
      await tester.unmountApp();
    });
  });
}
