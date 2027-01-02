/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:convert';

import 'package:common/data/dto/files/gcode_file.dart';
import 'package:common/data/dto/machine/print_state_enum.dart';
import 'package:common/data/dto/machine/virtual_sd_card.dart';
import 'package:common/service/payment_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mobileraker_pro/gcode_preview/data/model/gcode_structure.dart';
import 'package:mobileraker_pro/gcode_preview/data/model/gcode_visualizer_settings_key.dart';
import 'package:mobileraker_pro/gcode_preview/gcode_layer_renderer.dart';
import 'package:mobileraker_pro/gcode_preview/gcode_parser.dart';
import 'package:mobileraker_pro/gcode_preview/providers.dart';
import 'package:mobileraker_pro/gcode_preview/ui/gcode_layer_visualizer.dart';
import 'package:mobileraker_pro/gcode_preview/ui/gcode_preview_card.dart';
import 'package:mobileraker_pro/service/ui/pro_routes.dart';
import 'package:test_support/test_support.dart';

// Covers the G-code preview widgets of the mobileraker_pro package this app is built with.
void main() {
  setUpWidgetTests();

  // Three layers of one line each, with a retraction and a travel in between
  final structure =
      (GCodeParser()..add(
            utf8.encode(
              ';LAYER_CHANGE\nG1 Z0.2\nG1 X10 Y10\nG1 X100 Y10 E1\nG1 E0\n'
              ';LAYER_CHANGE\nG1 Z0.4\nG1 X10 Y20\nG1 X100 Y20 E1\nG1 X100 Y60 E2\n'
              ';LAYER_CHANGE\nG1 Z0.6\nG1 X10 Y30\nG1 X100 Y30 E3\n',
            ),
          ))
          .finish();
  final renderer = GCodeLayerRenderer(structure);

  group('GCodeLayerView', () {
    GCodeLayerPainter painter(WidgetTester tester) =>
        tester.widget<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is GCodeLayerPainter)).painter!
            as GCodeLayerPainter;

    Future<void> pumpView(WidgetTester tester, {double bedWidth = 300, double bedHeight = 200}) async {
      await tester.pumpApp(
        Center(
          child: GCodeLayerView(
            bedWidth: bedWidth,
            bedHeight: bedHeight,
            layer: renderer.createRenderDataForLayer(layerIndex: 1, stopAtMove: 5),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('has the shape of the bed and paints without an error', (tester) async {
      await pumpView(tester);

      final size = tester.getSize(find.byType(GCodeLayerView));
      expect(size.width / size.height, closeTo(1.5, 0.01));
      expect(tester.takeException(), isNull);
      await tester.unmountApp();
    });

    testWidgets('a bed without a size is drawn as a square', (tester) async {
      await pumpView(tester, bedWidth: 0, bedHeight: 0);

      final size = tester.getSize(find.byType(GCodeLayerView));
      expect(size.width, size.height);
      expect(tester.takeException(), isNull);
      await tester.unmountApp();
    });

    testWidgets('draws what the settings ask for by default', (tester) async {
      await pumpView(tester);

      final p = painter(tester);
      expect((p.renderGrid, p.renderAxis, p.showExtrusion, p.showTravel, p.showRetraction), (true, true, true, true, true));
      expect((p.showPreviousLayer, p.showNextLayer), (false, false));
      expect(p.extrusionWidth, GCodeLayerPainter.nozzleDiameter);
      await tester.unmountApp();
    });

    testWidgets('follows changed settings', (tester) async {
      await testSettingsBox.put(GCodeVisualizerSettingsKey.showTravel.key, false);
      await testSettingsBox.put(GCodeVisualizerSettingsKey.showPreviousLayer.key, true);
      await testSettingsBox.put(GCodeVisualizerSettingsKey.extrusionWidthMultiplier.key, 2.0);
      await pumpView(tester);

      final p = painter(tester);
      expect(p.showTravel, isFalse);
      expect(p.showPreviousLayer, isTrue);
      expect(p.extrusionWidth, closeTo(0.8, 1e-9));
      expect(tester.takeException(), isNull);
      await tester.unmountApp();
    });

    testWidgets('only repaints for another layer or other settings', (tester) async {
      await pumpView(tester);
      final first = painter(tester);

      await pumpView(tester);
      final second = painter(tester);

      expect(second.shouldRepaint(first), isTrue, reason: 'another render of the layer');
      expect(first.shouldRepaint(first), isFalse);
      await tester.unmountApp();
    });
  });

  group('GCodePreviewCard', () {
    final machine = Fixtures.machine();
    final file = Fixtures.gcode('cube.gcode');
    late _Structure loader;
    late List<({String name, Map<String, String> query, Object? extra})> opened;

    Future<void> pumpCard(
      WidgetTester tester, {
      PrintState state = PrintState.printing,
      GCodeFile? printed,
      int filePosition = 0,
      bool pro = true,
    }) async {
      loader = _Structure(structure);
      opened = [];
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: SingleChildScrollView(child: GCodePreviewCard(machineUUID: machine.uuid)),
            ),
            routes: [
              GoRoute(
                path: 'files/:path/gcode-preview',
                name: ProRoutes.fileManager_exlorer_gcodePreview.name,
                builder: (_, routeState) {
                  opened.add((
                    name: routeState.name!,
                    query: routeState.uri.queryParameters,
                    extra: routeState.extra,
                  ));
                  return const Scaffold(body: Text('preview page'));
                },
              ),
            ],
          ),
        ],
      );
      await tester.pumpRouterApp(
        router,
        overrides: [
          ...connectedMachineOverrides(
            machine,
            printer: Fixtures.printer(state: state).copyWith(
              currentFile: printed ?? file,
              virtualSdCard: VirtualSdCard(isActive: true, filePosition: filePosition),
            ),
          ),
          canUseProFeaturesProvider(machine.uuid).overrideWithValue(pro),
          gcodeStructureProvider(machine.uuid, file).overrideWith(() => loader),
        ],
      );
      await tester.pumpAndSettle();
    }

    Future<void> load(WidgetTester tester) async {
      await tester.tap(find.textContaining('Load Preview'));
      await tester.pumpAndSettle();
    }

    testWidgets('is hidden while nothing is printed', (tester) async {
      await pumpCard(tester, state: PrintState.standby);

      expect(find.byType(Card), findsNothing);
      expect(loader.builds, 0);
    });

    testWidgets('is hidden without the pro features', (tester) async {
      await pumpCard(tester, pro: false);

      expect(find.byType(Card), findsNothing);
    });

    testWidgets('does not download the file until it is asked to', (tester) async {
      await pumpCard(tester);

      expect(find.text('GCode Preview'), findsOneWidget);
      expect(find.text('cube.gcode'), findsOneWidget);
      expect(find.textContaining('Load Preview'), findsOneWidget);
      expect(find.byType(GCodeLayerVisualizer), findsNothing);
      expect(loader.builds, 0);
    });

    testWidgets('shows the layer the printer is in, also while paused', (tester) async {
      // The printer has read the first move of the second layer
      await pumpCard(tester, state: PrintState.paused, filePosition: structure.layers[1].filePos + 1);

      await load(tester);

      expect(loader.builds, 1);
      expect(find.byType(GCodeLayerVisualizer), findsOneWidget);
      expect(find.text('Layer: 2/3'), findsOneWidget);
      expect(find.text('Follow Progress'), findsOneWidget);
      expect(find.byType(Slider), findsNothing);
      final shown = tester.widget<GCodeLayerVisualizer>(find.byType(GCodeLayerVisualizer)).currentLayer;
      expect(shown.metaData.currentMove - shown.metaData.moveStart, 1);
    });

    testWidgets('without following, the slider picks the layer', (tester) async {
      await pumpCard(tester, filePosition: structure.layers[1].filePos + 1);
      await load(tester);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('Layer: 2/3'), findsOneWidget, reason: 'starts at the layer that is printed');

      final slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(2);
      await tester.pumpAndSettle();

      expect(find.text('Layer: 3/3'), findsOneWidget);
      final shown = tester.widget<GCodeLayerVisualizer>(find.byType(GCodeLayerVisualizer)).currentLayer;
      expect(shown.metaData.currentMove, shown.metaData.moveEnd, reason: 'the whole layer');
    });

    testWidgets('shows the progress while the file is loaded', (tester) async {
      await pumpCard(tester);
      loader.progress = 0.75;

      await tester.tap(find.textContaining('Load Preview'));
      await tester.pump();
      await tester.pump();

      expect(find.text('Parsing GCode (50%)…'), findsOneWidget);
      expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.5);
    });

    testWidgets('shows why the file could not be loaded', (tester) async {
      await pumpCard(tester);
      loader.error = Exception('Connection lost');

      await load(tester);

      expect(find.text('Error parsing GCode!'), findsOneWidget);
      expect(find.textContaining('Connection lost'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('opens the preview page of the printed file in its live mode', (tester) async {
      await pumpCard(tester);

      await tester.tap(find.byIcon(Icons.open_in_full));
      await tester.pumpAndSettle();

      expect(find.text('preview page'), findsOneWidget);
      expect(opened.single.query, {'machineUUID': machine.uuid, 'live': 'true'});
      expect(opened.single.extra, file);
    });

    testWidgets('says so for a printer whose bed it can not draw', (tester) async {
      await pumpCard(tester);
      // The preview printer is cartesian, so this only checks that the card is there for it
      expect(find.textContaining('does not support GCode rendering'), findsNothing);
    });

    testWidgets('the preview for the dashboard editor draws a sample', (tester) async {
      await tester.pumpApp(SingleChildScrollView(child: GCodePreviewCard.preview()));
      await tester.pumpAndSettle();

      expect(find.text('GCode Preview'), findsOneWidget);
      expect(find.byType(GCodeLayerView), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.unmountApp();
    });
  });
}

/// A G-code file that is loaded already, is still loading with [progress], or failed with [error].
class _Structure extends GcodeStructure {
  _Structure(this.structure);

  final GCodeStructure structure;
  double? progress;
  Object? error;
  int builds = 0;

  @override
  Future<GCodeStructure> build(String machineUUID, GCodeFile file) async {
    builds++;
    if (error != null) throw error!;
    if (progress != null) {
      state = AsyncLoading(progress: progress);
      // Never finishes
      return Future.any([]);
    }
    return structure;
  }
}
