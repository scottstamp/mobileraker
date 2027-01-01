/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/data/dto/jrpc/rpc_response.dart';
import 'package:common/data/dto/machine/afc/afc_lane.dart';
import 'package:common/data/dto/pagination_result.dart';
import 'package:common/service/ui/bottom_sheet_service_interface.dart';
import 'package:common/service/ui/snackbar_service_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/misc.dart' show Override;
import 'package:mobileraker/service/ui/bottom_sheet_service_impl.dart';
import 'package:mobileraker/ui/components/bottomsheet/afc_lane_edit_sheet.dart';
import 'package:mobileraker/ui/components/bottomsheet/color_picker_sheet.dart';
import 'package:mobileraker_pro/spoolman/dto/get_spool.dart';
import 'package:mobileraker_pro/spoolman/nfc/nfc_tag_reader.dart';
import 'package:mobileraker_pro/spoolman/service/spoolman_service.dart';
import 'package:mobileraker_pro/spoolman/spoolman_server_info.dart';
import 'package:mobileraker_pro/spoolman/ui/select_spoolman_sheet.dart';
import 'package:test_support/test_support.dart';

import '../../../../helpers/fake_spoolman.dart';
import '../../../../helpers/sheet_router.dart';

void main() {
  setUpWidgetTests();

  const lane = AfcLane(
    name: 'CANVAS_3',
    unit: 'CANVAS_1',
    color: '#FF8B00',
    material: 'PLA',
    weight: 806.72,
    map: ['T3'],
    prep: true,
    load: true,
  );

  Future<Future<BottomSheetResult>> open(
    WidgetTester tester, {
    AfcLane lane = lane,
    List<String> runoutLanes = const ['CANVAS_1', 'CANVAS_2', 'CANVAS_4'],
    bool canLoad = false,
    bool canUnload = false,
    bool canEject = false,
    String? spoolmanMachineUUID,
    bool afcHasSpoolman = false,
    List<Override> overrides = const [],
  }) => tester.openSheet(
    BottomSheetConfig(
      type: SheetType.afcLaneEdit,
      data: AfcLaneEditSheetArgs(
        lane: lane,
        runoutLanes: runoutLanes,
        canLoad: canLoad,
        canUnload: canUnload,
        canEject: canEject,
        spoolmanMachineUUID: spoolmanMachineUUID,
        afcHasSpoolman: afcHasSpoolman,
      ),
    ),
    overrides: overrides,
  );

  Finder actionButton(String label) => find.descendant(
    of: find.byKey(AfcLaneEditSheet.actionsKey),
    matching: find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is OutlinedButton)),
  );

  bool isEnabled(WidgetTester tester, String label) => tester.widget<OutlinedButton>(actionButton(label)).enabled;

  Finder runoutChip(String label) =>
      find.descendant(of: find.byKey(AfcLaneEditSheet.runoutKey), matching: find.widgetWithText(ChoiceChip, label));

  bool isSelected(WidgetTester tester, Finder chip) => tester.widget<ChoiceChip>(chip).selected;

  Future<void> tapRunout(WidgetTester tester, String label) async {
    await tester.ensureVisible(runoutChip(label));
    await tester.pumpAndSettle();
    await tester.tap(runoutChip(label));
    await tester.pumpAndSettle();
  }

  String textOf(WidgetTester tester, Key key) => tester.widget<TextField>(find.byKey(key)).controller!.text;

  FilledButton saveButton(WidgetTester tester) => tester.widget<FilledButton>(find.byType(FilledButton));

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the filament of the lane', (tester) async {
    await open(tester);

    expect(find.text('Edit CANVAS_3'), findsOneWidget);
    expect(find.text('#FF8B00'), findsOneWidget);
    expect(textOf(tester, AfcLaneEditSheet.materialFieldKey), 'PLA');
    expect(textOf(tester, AfcLaneEditSheet.weightFieldKey), '807');
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'PLA')).selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('can not be saved while nothing was changed', (tester) async {
    await open(tester);

    expect(saveButton(tester).onPressed, isNull);
  });

  testWidgets('pops with the changed values only', (tester) async {
    final result = await open(tester);

    await tester.enterText(find.byKey(AfcLaneEditSheet.weightFieldKey), '500');
    await tester.pumpAndSettle();
    await save(tester);

    final popped = await result;
    expect(popped.confirmed, isTrue);
    expect(popped.data, const AfcLaneEdit(weight: 500));
  });

  testWidgets('a material chip sets the material', (tester) async {
    final result = await open(tester);

    await tester.tap(find.widgetWithText(ChoiceChip, 'PETG'));
    await tester.pumpAndSettle();
    expect(textOf(tester, AfcLaneEditSheet.materialFieldKey), 'PETG');
    await save(tester);

    expect((await result).data, const AfcLaneEdit(material: 'PETG'));
  });

  testWidgets('a typed material and weight are popped together', (tester) async {
    final result = await open(tester);

    await tester.enterText(find.byKey(AfcLaneEditSheet.materialFieldKey), 'PA6-CF');
    await tester.enterText(find.byKey(AfcLaneEditSheet.weightFieldKey), '250');
    await tester.pumpAndSettle();
    await save(tester);

    expect((await result).data, const AfcLaneEdit(material: 'PA6-CF', weight: 250));
  });

  testWidgets('a material that can not be sent as G-code is rejected', (tester) async {
    await open(tester);

    await tester.enterText(find.byKey(AfcLaneEditSheet.materialFieldKey), 'PLA ; M112');
    await tester.pumpAndSettle();

    expect(find.text('Only letters, digits and + - _ . are allowed'), findsOneWidget);
    expect(saveButton(tester).onPressed, isNull);
  });

  testWidgets('a weight above the maximum is rejected', (tester) async {
    await open(tester);

    await tester.enterText(find.byKey(AfcLaneEditSheet.weightFieldKey), '${AfcLaneEditSheet.maxWeight + 1}');
    await tester.pumpAndSettle();

    expect(find.text('Enter a weight of up to ${AfcLaneEditSheet.maxWeight} g'), findsOneWidget);
    expect(saveButton(tester).onPressed, isNull);
  });

  testWidgets('cancel dismisses the sheet', (tester) async {
    final result = await open(tester);

    await tester.enterText(find.byKey(AfcLaneEditSheet.weightFieldKey), '500');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await tester.pumpAndSettle();

    final popped = await result;
    expect(popped.confirmed, isFalse);
    expect(popped.data, isNull);
  });

  testWidgets('the color opens the color picker and takes the picked color', (tester) async {
    final result = await open(tester);

    await tester.tap(find.byKey(AfcLaneEditSheet.colorTileKey));
    await tester.pumpAndSettle();
    expect(find.byType(ColorPickerSheet), findsOneWidget);

    // The picker starts with the lane's color: selecting it right away changes nothing
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();

    expect(find.byType(ColorPickerSheet), findsNothing);
    expect(find.text('#FF8B00'), findsOneWidget);
    expect(saveButton(tester).onPressed, isNull);
    expect(result, isA<Future<BottomSheetResult>>());
  });

  testWidgets('no runout lane is shown as None', (tester) async {
    await open(tester);

    expect(isSelected(tester, runoutChip('None')), isTrue);
    for (final other in ['CANVAS_1', 'CANVAS_2', 'CANVAS_4']) {
      expect(isSelected(tester, runoutChip(other)), isFalse);
    }
  });

  testWidgets('the runout lane of the lane is selected', (tester) async {
    await open(tester, lane: lane.copyWith(runoutLane: 'CANVAS_2'));

    expect(isSelected(tester, runoutChip('CANVAS_2')), isTrue);
    expect(isSelected(tester, runoutChip('None')), isFalse);
    expect(saveButton(tester).onPressed, isNull);
  });

  testWidgets('the lane itself is not offered as its runout lane', (tester) async {
    await open(tester, runoutLanes: const ['CANVAS_1', 'CANVAS_3', 'CANVAS_4']);

    expect(runoutChip('CANVAS_1'), findsOneWidget);
    expect(runoutChip('CANVAS_3'), findsNothing);
  });

  testWidgets('choosing a lane pops with it as the new runout lane', (tester) async {
    final result = await open(tester);

    await tapRunout(tester, 'CANVAS_4');
    expect(isSelected(tester, runoutChip('CANVAS_4')), isTrue);
    await save(tester);

    expect((await result).data, const AfcLaneEdit(runoutChanged: true, runoutLane: 'CANVAS_4'));
  });

  testWidgets('choosing None pops with no runout lane', (tester) async {
    final result = await open(tester, lane: lane.copyWith(runoutLane: 'CANVAS_2'));

    await tapRunout(tester, 'None');
    await save(tester);

    final edit = (await result).data as AfcLaneEdit;
    expect(edit.runoutChanged, isTrue);
    expect(edit.runoutLane, isNull);
    expect(edit.color ?? edit.material ?? edit.weight, isNull);
  });

  testWidgets('choosing the current runout lane again is no change', (tester) async {
    await open(tester, lane: lane.copyWith(runoutLane: 'CANVAS_2'));

    await tapRunout(tester, 'None');
    expect(saveButton(tester).onPressed, isNotNull);
    await tapRunout(tester, 'CANVAS_2');

    expect(saveButton(tester).onPressed, isNull);
  });

  testWidgets('without other lanes there is no runout lane to pick', (tester) async {
    await open(tester, runoutLanes: const []);

    expect(find.byKey(AfcLaneEditSheet.runoutKey), findsNothing);
    expect(find.text('Runout lane'), findsNothing);
  });

  testWidgets('a lane without filament data starts empty', (tester) async {
    final result = await open(tester, lane: const AfcLane(name: 'lane4'));

    expect(textOf(tester, AfcLaneEditSheet.materialFieldKey), isEmpty);
    expect(textOf(tester, AfcLaneEditSheet.weightFieldKey), isEmpty);
    expect(saveButton(tester).onPressed, isNull);

    await tester.tap(find.widgetWithText(ChoiceChip, 'ABS'));
    await tester.enterText(find.byKey(AfcLaneEditSheet.weightFieldKey), '1000');
    await tester.pumpAndSettle();
    await save(tester);

    expect((await result).data, const AfcLaneEdit(material: 'ABS', weight: 1000));
  });

  group('load, unload and eject', () {
    testWidgets('a lane with filament has the three buttons, enabled as the caller says', (tester) async {
      await open(tester, canEject: true);

      expect(isEnabled(tester, 'Load'), isFalse);
      expect(isEnabled(tester, 'Unload'), isFalse);
      expect(isEnabled(tester, 'Eject'), isTrue);
    });

    testWidgets('a lane without filament has no buttons', (tester) async {
      await open(tester, lane: const AfcLane(name: 'CANVAS_4'), canLoad: true, canEject: true);

      expect(find.byKey(AfcLaneEditSheet.actionsKey), findsNothing);
    });

    for (final (label, action) in [
      ('Load', AfcLaneAction.load),
      ('Unload', AfcLaneAction.unload),
      ('Eject', AfcLaneAction.eject),
    ]) {
      testWidgets('$label pops with the action', (tester) async {
        final result = await open(tester, canLoad: true, canUnload: true, canEject: true);

        await tester.tap(actionButton(label));
        await tester.pumpAndSettle();

        final res = await result;
        expect(res.confirmed, isTrue);
        expect(res.data, action);
      });
    }

    testWidgets('a disabled button does nothing', (tester) async {
      await open(tester, canEject: true);

      await tester.tap(actionButton('Load'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text('Edit CANVAS_3'), findsOneWidget, reason: 'still open');
    });

    testWidgets('the buttons do not save what was typed', (tester) async {
      final result = await open(tester, canEject: true);
      await tester.enterText(find.byKey(AfcLaneEditSheet.weightFieldKey), '500');
      await tester.pumpAndSettle();

      await tester.tap(actionButton('Eject'));
      await tester.pumpAndSettle();

      expect((await result).data, AfcLaneAction.eject);
    });
  });

  group('Spoolman spool', () {
    const machineUUID = 'machine-with-spoolman';
    final filament = SpoolmanFixtures.filament(10, 'Galaxy Black', vendor: SpoolmanFixtures.vendor(1, 'Prusament'));
    final spools = [for (final id in [11, 12, 13]) SpoolmanFixtures.spool(id, filament)];
    final spoolTile = find.byKey(AfcLaneEditSheet.spoolTileKey);

    TextButton selectButton(WidgetTester tester) => tester.widget<TextButton>(
      find.descendant(of: spoolTile, matching: find.byWidgetPredicate((w) => w is TextButton)),
    );

    late _Spoolman service;

    /// Overrides for the sheet that picks the spool: a Spoolman with the [spools] and no active one.
    List<Override> spoolman() => [
      spoolmanServiceProvider(machineUUID).overrideWithValue(service = _Spoolman()),
      spoolListProvider(machineUUID).overrideWith((ref) async => PaginationResult(spools, spools.length, 0, 1000)),
      spoolmanServerInfoProvider(machineUUID).overrideWith(
        (ref) async => const SpoolmanServerInfo(
          version: '0.27.1',
          debugMode: false,
          automaticBackups: true,
          dataDir: '',
          logsDir: '',
          backupsDir: '',
          dbType: 'sqlite',
          gitCommit: '',
        ),
      ),
      nfcTagReaderProvider.overrideWithValue(_NoNfc()),
      snackBarServiceProvider.overrideWithValue(FakeSnackBarService()),
    ];

    testWidgets('is not offered without Spoolman', (tester) async {
      await open(tester);

      expect(spoolTile, findsNothing);
    });

    testWidgets('can not be picked while AFC has not found Spoolman, with the reason', (tester) async {
      await open(tester, spoolmanMachineUUID: machineUUID);

      expect(find.text('AFC has not found Spoolman yet. It looks for it when Klipper starts.'), findsOneWidget);
      expect(selectButton(tester).onPressed, isNull);
    });

    testWidgets('a lane without a spool offers to select one', (tester) async {
      await open(tester, spoolmanMachineUUID: machineUUID, afcHasSpoolman: true);

      expect(find.descendant(of: spoolTile, matching: find.text('Spoolman')), findsOneWidget);
      expect(find.text('AFC takes color, material and weight from the Spoolman spool.'), findsOneWidget);
      expect(selectButton(tester).onPressed, isNotNull);
      expect(find.byTooltip('Remove'), findsNothing);
    });

    testWidgets('picking a spool pops with it, Moonraker keeps its active spool', (tester) async {
      final result = await open(
        tester,
        lane: lane.copyWith(spoolId: 12),
        spoolmanMachineUUID: machineUUID,
        afcHasSpoolman: true,
        overrides: spoolman(),
      );

      await tester.tap(find.text('Select Spool'));
      await tester.pumpAndSettle();

      // The spool of the lane is marked and comes first
      final tiles = tester.widgetList<SpoolTile>(find.byType(SpoolTile)).toList();
      expect(tiles.first.spool.id, 12);
      expect(tiles.first.active, isTrue);
      expect(tiles.where((tile) => tile.active), hasLength(1));

      await tester.tap(find.text('#13 Galaxy Black', findRichText: true));
      await tester.pumpAndSettle();

      expect((await result).data, const AfcLaneSpool(13));
      expect(service.activated, isEmpty);
    });

    testWidgets('closing the spools without picking keeps the lane sheet open', (tester) async {
      await open(tester, spoolmanMachineUUID: machineUUID, afcHasSpoolman: true, overrides: spoolman());
      await tester.tap(find.text('Select Spool'));
      await tester.pumpAndSettle();
      expect(find.byType(SpoolTile), findsNWidgets(3));

      // The back gesture of the phone
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.byType(SpoolTile), findsNothing);
      expect(find.text('Edit CANVAS_3'), findsOneWidget);
    });

    testWidgets('the spool of a lane is shown and can be removed', (tester) async {
      final result = await open(
        tester,
        lane: lane.copyWith(spoolId: 12),
        spoolmanMachineUUID: machineUUID,
        afcHasSpoolman: true,
      );

      expect(find.text('Spool #12'), findsOneWidget);

      await tester.tap(find.byTooltip('Remove'));
      await tester.pumpAndSettle();

      expect((await result).data, const AfcLaneSpool(null));
    });
  });
}

class _Spoolman extends Fake implements SpoolmanService {
  final List<int> activated = [];

  @override
  Future<RpcResponse> setActiveSpool(GetSpool spool) async {
    activated.add(spool.id);
    return const RpcResponse(jsonrpc: '2.0', id: 1, result: {});
  }
}

class _NoNfc implements NfcTagReader {
  @override
  Future<NfcState> state() async => NfcState.unsupported;

  @override
  Future<ScannedTag?> read({required String iosAlertMessage}) async => null;

  @override
  Future<void> finish({String? iosAlertMessage, String? iosErrorMessage}) async {}
}
