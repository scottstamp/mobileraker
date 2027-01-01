/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/data/dto/machine/afc/afc.dart';
import 'package:common/data/dto/machine/afc/afc_lane.dart';
import 'package:common/data/dto/machine/print_state_enum.dart';
import 'package:common/data/dto/server/klipper.dart';
import 'package:common/service/setting_service.dart';
import 'package:common/service/ui/bottom_sheet_service_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker/service/ui/bottom_sheet_service_impl.dart';
import 'package:mobileraker/ui/components/bottomsheet/afc_lane_edit_sheet.dart';
import 'package:mobileraker/ui/screens/dashboard/components/afc_card.dart';
import 'package:test_support/test_support.dart';

void main() {
  setUpWidgetTests();

  final machine = Fixtures.machine();
  final hadAfcKey = CompositeKey.keyWithString(UiKeys.hadAfc, machine.uuid).key;
  late FakeJsonRpcClient rpc;
  late FakeBottomSheetService sheets;

  const afc = Afc(currentLoad: 'CANVAS_1', currentState: 'Idle', lanes: ['CANVAS_1', 'CANVAS_2', 'CANVAS_3']);
  const lanes = {
    // Not in the order of AFC
    'CANVAS_3': AfcLane(name: 'CANVAS_3', unit: 'CANVAS_1', map: ['T1']),
    'CANVAS_1': AfcLane(
      name: 'CANVAS_1',
      unit: 'CANVAS_1',
      color: '#000000',
      material: 'PETG',
      weight: 741.94,
      map: ['T0'],
      prep: true,
      load: true,
      toolLoaded: true,
    ),
    'CANVAS_2': AfcLane(
      name: 'CANVAS_2',
      unit: 'CANVAS_1',
      color: '#FF8B00',
      material: 'PLA',
      weight: 806.72,
      map: ['T2'],
      runoutLane: 'CANVAS_1',
      prep: true,
      load: true,
    ),
  };

  Future<void> pumpCard(
    WidgetTester tester, {
    Afc? afc = afc,
    Map<String, AfcLane> lanes = lanes,
    KlipperState klippy = KlipperState.ready,
    PrintState printState = PrintState.standby,
    BottomSheetResult? sheetResult,
  }) async {
    rpc = FakeJsonRpcClient();
    sheets = FakeBottomSheetService(result: sheetResult);
    await tester.pumpApp(
      SingleChildScrollView(child: AfcCard(machineUUID: machine.uuid)),
      overrides: [
        ...uiServiceOverrides(bottomSheets: sheets),
        ...connectedMachineOverrides(
          machine,
          client: rpc,
          klipper: Fixtures.klipper(state: klippy),
          printer: Fixtures.printer(state: printState).copyWith(afc: afc, afcLanes: lanes),
        ),
      ],
    );
    await tester.pumpAndSettle();
  }

  List<String> scripts() => [
    for (final c in rpc.calls)
      if (c.method == 'printer.gcode.script') c.params['script'] as String,
  ];

  // Nothing in the toolhead
  final freeAfc = afc.copyWith(currentLoad: null);
  final freeLanes = {...lanes, 'CANVAS_1': lanes['CANVAS_1']!.copyWith(toolLoaded: false)};

  // The buttons with the [label] of the lanes with filament, in the order of the lanes: CANVAS_1, CANVAS_2
  Finder action(String label) =>
      find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is OutlinedButton));

  bool enabled(WidgetTester tester, String label, int lane) =>
      tester.widget<OutlinedButton>(action(label).at(lane)).enabled;

  testWidgets('shows the lanes with their filament', (tester) async {
    await pumpCard(tester);

    expect(find.text('AFC'), findsOneWidget);
    expect(find.text('Idle'), findsOneWidget);
    expect(find.text('PETG · 742 g'), findsOneWidget);
    expect(find.text('T0'), findsOneWidget);
    expect(find.text('PLA · 807 g · Runout: CANVAS_1'), findsOneWidget);
    expect(find.text('T2'), findsOneWidget);
    expect(find.text('Empty'), findsOneWidget);
    // Only the lane in the toolhead
    expect(find.text('Loaded'), findsOneWidget);
    await tester.unmountApp();
  });

  testWidgets('lists the lanes in the order of AFC', (tester) async {
    await pumpCard(tester);

    final tops = [
      for (final name in ['CANVAS_1', 'CANVAS_2', 'CANVAS_3']) tester.getTopLeft(find.text(name)).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(tops.toSet(), hasLength(3));
    await tester.unmountApp();
  });

  testWidgets('shows the message of AFC instead of its state', (tester) async {
    await pumpCard(
      tester,
      afc: afc.copyWith(currentState: 'Error', errorState: true, message: 'CANVAS_2 failed to load'),
    );

    expect(find.text('CANVAS_2 failed to load'), findsOneWidget);
    expect(find.text('Error'), findsNothing);
    await tester.unmountApp();
  });

  testWidgets('is hidden when the printer has no AFC', (tester) async {
    await pumpCard(tester, afc: null, lanes: const {});

    expect(find.byType(Card), findsNothing);
    await tester.unmountApp();
  });

  testWidgets('remembers that the machine has AFC', (tester) async {
    await pumpCard(tester);

    expect(testSettingsBox.get(hadAfcKey), isTrue);
    await tester.unmountApp();
  });

  testWidgets('remembers that the machine has no AFC', (tester) async {
    await pumpCard(tester, afc: null, lanes: const {});

    expect(testSettingsBox.get(hadAfcKey), isFalse);
    await tester.unmountApp();
  });

  testWidgets('is hidden once AFC is removed from a machine that had it', (tester) async {
    await testSettingsBox.put(hadAfcKey, true);
    await pumpCard(tester, afc: null, lanes: const {});

    expect(tester.takeException(), isNull);
    expect(find.byType(Card), findsNothing);
    await tester.unmountApp();
  });

  testWidgets('tapping a lane opens the edit sheet for it', (tester) async {
    await pumpCard(tester);

    await tester.tap(find.text('CANVAS_2'));
    await tester.pumpAndSettle();

    expect(sheets.shown, hasLength(1));
    expect(sheets.shown.single.type, SheetType.afcLaneEdit);
    final args = sheets.shown.single.data as AfcLaneEditSheetArgs;
    expect(args.lane, lanes['CANVAS_2']);
    // The other lanes, in the order of AFC
    expect(args.runoutLanes, ['CANVAS_1', 'CANVAS_3']);
    expect(scripts(), isEmpty);
    await tester.unmountApp();
  });

  testWidgets('sends what was changed in the edit sheet to the printer', (tester) async {
    await pumpCard(
      tester,
      sheetResult: BottomSheetResult.confirmed(const AfcLaneEdit(color: '00FF00', material: 'ABS', weight: 500)),
    );

    await tester.tap(find.text('CANVAS_2'));
    await tester.pumpAndSettle();

    expect(scripts(), [
      'SET_COLOR LANE=CANVAS_2 COLOR=00FF00\nSET_MATERIAL LANE=CANVAS_2 MATERIAL=ABS\nSET_WEIGHT LANE=CANVAS_2 WEIGHT=500',
    ]);
    await tester.unmountApp();
  });

  testWidgets('only sends the values that were changed', (tester) async {
    await pumpCard(tester, sheetResult: BottomSheetResult.confirmed(const AfcLaneEdit(weight: 1000)));

    await tester.tap(find.text('CANVAS_3'));
    await tester.pumpAndSettle();

    expect(scripts(), ['SET_WEIGHT LANE=CANVAS_3 WEIGHT=1000']);
    await tester.unmountApp();
  });

  testWidgets('sets the runout lane chosen in the edit sheet', (tester) async {
    await pumpCard(
      tester,
      sheetResult: BottomSheetResult.confirmed(const AfcLaneEdit(runoutChanged: true, runoutLane: 'CANVAS_3')),
    );

    await tester.tap(find.text('CANVAS_1'));
    await tester.pumpAndSettle();

    expect(scripts(), ['SET_RUNOUT LANE=CANVAS_1 RUNOUT=CANVAS_3']);
    await tester.unmountApp();
  });

  testWidgets('removes the runout lane', (tester) async {
    await pumpCard(tester, sheetResult: BottomSheetResult.confirmed(const AfcLaneEdit(runoutChanged: true)));

    await tester.tap(find.text('CANVAS_2'));
    await tester.pumpAndSettle();

    expect(scripts(), ['SET_RUNOUT LANE=CANVAS_2 RUNOUT=NONE']);
    await tester.unmountApp();
  });

  testWidgets('sends the filament before the runout lane', (tester) async {
    await pumpCard(
      tester,
      sheetResult: BottomSheetResult.confirmed(
        const AfcLaneEdit(material: 'PETG', runoutChanged: true, runoutLane: 'CANVAS_1'),
      ),
    );

    await tester.tap(find.text('CANVAS_3'));
    await tester.pumpAndSettle();

    expect(scripts(), ['SET_MATERIAL LANE=CANVAS_3 MATERIAL=PETG', 'SET_RUNOUT LANE=CANVAS_3 RUNOUT=CANVAS_1']);
    await tester.unmountApp();
  });

  testWidgets('lanes can not be edited while Klipper can not receive commands', (tester) async {
    await pumpCard(tester, klippy: KlipperState.shutdown);

    await tester.tap(find.text('CANVAS_2'));
    await tester.pumpAndSettle();

    expect(sheets.shown, isEmpty);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tester.unmountApp();
  });

  group('load, unload and eject', () {
    testWidgets('only lanes with filament have the buttons', (tester) async {
      await pumpCard(tester);

      expect(action('Load'), findsNWidgets(2));
      expect(action('Unload'), findsNWidgets(2));
      expect(action('Eject'), findsNWidgets(2));
      await tester.unmountApp();
    });

    testWidgets('the lane in the toolhead can only be unloaded', (tester) async {
      await pumpCard(tester);

      expect(enabled(tester, 'Load', 0), isFalse);
      expect(enabled(tester, 'Unload', 0), isTrue);
      expect(enabled(tester, 'Eject', 0), isFalse);
      await tester.unmountApp();
    });

    testWidgets('the other lanes can only be ejected while a lane is in the toolhead', (tester) async {
      await pumpCard(tester);

      expect(enabled(tester, 'Load', 1), isFalse);
      expect(enabled(tester, 'Unload', 1), isFalse);
      expect(enabled(tester, 'Eject', 1), isTrue);
      await tester.unmountApp();
    });

    testWidgets('the lane AFC reports as loaded counts as in the toolhead', (tester) async {
      await pumpCard(tester, lanes: freeLanes);

      expect(enabled(tester, 'Unload', 0), isTrue);
      expect(enabled(tester, 'Eject', 0), isFalse);
      expect(enabled(tester, 'Load', 1), isFalse);
      await tester.unmountApp();
    });

    testWidgets('every lane can be loaded or ejected while the toolhead is free', (tester) async {
      await pumpCard(tester, afc: freeAfc, lanes: freeLanes);

      for (final lane in [0, 1]) {
        expect(enabled(tester, 'Load', lane), isTrue);
        expect(enabled(tester, 'Unload', lane), isFalse);
        expect(enabled(tester, 'Eject', lane), isTrue);
      }
      await tester.unmountApp();
    });

    testWidgets('a lane in another toolhead does not block loading', (tester) async {
      await pumpCard(
        tester,
        lanes: {
          ...lanes,
          'CANVAS_1': lanes['CANVAS_1']!.copyWith(extruder: 'extruder'),
          'CANVAS_2': lanes['CANVAS_2']!.copyWith(extruder: 'extruder1'),
        },
      );

      expect(enabled(tester, 'Load', 0), isFalse);
      expect(enabled(tester, 'Load', 1), isTrue);
      await tester.unmountApp();
    });

    testWidgets('a lane in the same toolhead blocks loading', (tester) async {
      await pumpCard(
        tester,
        lanes: {
          ...lanes,
          'CANVAS_1': lanes['CANVAS_1']!.copyWith(extruder: 'extruder'),
          'CANVAS_2': lanes['CANVAS_2']!.copyWith(extruder: 'extruder'),
        },
      );

      expect(enabled(tester, 'Load', 1), isFalse);
      await tester.unmountApp();
    });

    testWidgets('nothing is unloaded during a print, other lanes can still be ejected', (tester) async {
      await pumpCard(tester, printState: PrintState.printing);

      expect(enabled(tester, 'Unload', 0), isFalse);
      expect(enabled(tester, 'Eject', 0), isFalse);
      expect(enabled(tester, 'Eject', 1), isTrue);
      await tester.unmountApp();
    });

    testWidgets('nothing is loaded during a print', (tester) async {
      await pumpCard(tester, afc: freeAfc, lanes: freeLanes, printState: PrintState.printing);

      expect(enabled(tester, 'Load', 0), isFalse);
      expect(enabled(tester, 'Load', 1), isFalse);
      await tester.unmountApp();
    });

    testWidgets('a paused print allows to unload', (tester) async {
      await pumpCard(tester, printState: PrintState.paused);

      expect(enabled(tester, 'Unload', 0), isTrue);
      await tester.unmountApp();
    });

    testWidgets('a paused print allows to load', (tester) async {
      await pumpCard(tester, afc: freeAfc, lanes: freeLanes, printState: PrintState.paused);

      expect(enabled(tester, 'Load', 1), isTrue);
      await tester.unmountApp();
    });

    testWidgets('all buttons are disabled while Klipper can not receive commands', (tester) async {
      await pumpCard(tester, afc: freeAfc, lanes: freeLanes, klippy: KlipperState.shutdown);

      for (final label in ['Load', 'Unload', 'Eject']) {
        expect(enabled(tester, label, 0), isFalse, reason: label);
        expect(enabled(tester, label, 1), isFalse, reason: label);
      }
      await tester.unmountApp();
    });

    testWidgets('unload sends TOOL_UNLOAD for the lane', (tester) async {
      await pumpCard(tester);

      await tester.tap(action('Unload').at(0));
      await tester.pumpAndSettle();

      expect(scripts(), ['TOOL_UNLOAD LANE=CANVAS_1']);
      expect(sheets.shown, isEmpty);
      await tester.unmountApp();
    });

    testWidgets('eject sends LANE_UNLOAD for the lane', (tester) async {
      await pumpCard(tester);

      await tester.tap(action('Eject').at(1));
      await tester.pumpAndSettle();

      expect(scripts(), ['LANE_UNLOAD LANE=CANVAS_2']);
      expect(sheets.shown, isEmpty);
      await tester.unmountApp();
    });

    testWidgets('load sends CHANGE_TOOL for the lane', (tester) async {
      await pumpCard(tester, afc: freeAfc, lanes: freeLanes);

      await tester.tap(action('Load').at(1));
      await tester.pumpAndSettle();

      expect(scripts(), ['CHANGE_TOOL LANE=CANVAS_2']);
      expect(sheets.shown, isEmpty);
      await tester.unmountApp();
    });

    testWidgets('a disabled button sends nothing', (tester) async {
      await pumpCard(tester);

      await tester.tap(action('Load').at(1), warnIfMissed: false);
      await tester.tap(action('Eject').at(0), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(scripts(), isEmpty);
      await tester.unmountApp();
    });
  });
}
