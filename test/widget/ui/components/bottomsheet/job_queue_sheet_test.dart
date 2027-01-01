/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/service/ui/bottom_sheet_service_interface.dart';
import 'package:common/service/ui/dialog_service_interface.dart';
import 'package:common/service/ui/snackbar_service_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/job_queue/ui/job_queue_sheet.dart';
import 'package:mobileraker_pro/service/ui/pro_sheet_type.dart';
import 'package:test_support/test_support.dart';

import '../../../../helpers/sheet_router.dart';

// Covers the job queue sheet of the mobileraker_pro package this app is built with.
void main() {
  setUpWidgetTests();

  final machine = Fixtures.machine();
  late FakeJsonRpcClient rpc;
  late FakeSnackBarService snackBars;
  late FakeDialogService dialogs;

  Map<String, dynamic> job(String id, String filename) => {
    'filename': filename,
    'job_id': id,
    'time_added': 1636151050.7666452,
    'time_in_queue': 21.89,
  };

  final twoJobs = [job('A', 'benchy.gcode'), job('B', 'calibration/cube.gcode')];

  Future<void> open(
    WidgetTester tester, {
    List<Map<String, dynamic>>? jobs,
    String state = 'ready',
    DialogResponse? dialogResponse,
  }) async {
    final status = {'queued_jobs': jobs ?? twoJobs, 'queue_state': state};
    rpc = FakeJsonRpcClient(
      responses: {
        for (final method in ['status', 'delete_job', 'pause', 'start']) 'server.job_queue.$method': (_) => status,
      },
    );
    snackBars = FakeSnackBarService();
    dialogs = FakeDialogService(response: dialogResponse);
    await tester.openSheet(
      BottomSheetConfig(type: ProSheetType.jobQueueMenu),
      overrides: [
        snackBarServiceProvider.overrideWithValue(snackBars),
        dialogServiceProvider.overrideWithValue(dialogs),
        ...connectedMachineOverrides(machine, client: rpc, klipper: Fixtures.klipper(components: ['job_queue'])),
      ],
    );
  }

  /// Method and params of the requests after the queue was loaded.
  List<List<Object?>> requests() => [
    for (final call in rpc.calls)
      if (call.method != 'server.job_queue.status') [call.method, call.params],
  ];

  testWidgets('lists the queued jobs, the first one as the next print', (tester) async {
    await open(tester);

    expect(find.text('Job Queue'), findsOneWidget);
    expect(find.text('2 jobs · Running'), findsOneWidget);
    expect(find.byKey(JobQueueBottomSheet.jobsKey), findsOneWidget);
    expect(find.text('benchy.gcode'), findsOneWidget);
    expect(find.text('cube.gcode'), findsOneWidget, reason: 'the folder is not part of the title');
    expect(find.textContaining('calibration · '), findsOneWidget);
    expect(find.text('Next print job'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Next print job')).dy,
      lessThan(tester.getTopLeft(find.text('cube.gcode')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty queue says so and can not be cleared', (tester) async {
    await open(tester, jobs: const []);

    expect(find.byKey(JobQueueBottomSheet.emptyKey), findsOneWidget);
    expect(find.text('0 jobs · Running'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed, isNull);
  });

  testWidgets('a single job is counted in singular', (tester) async {
    await open(tester, jobs: [job('A', 'benchy.gcode')]);

    expect(find.text('1 job · Running'), findsOneWidget);
  });

  testWidgets('removing a job removes just that job', (tester) async {
    await open(tester);

    await tester.tap(find.byTooltip('Remove').last);
    await tester.pumpAndSettle();

    expect(requests(), [
      [
        'server.job_queue.delete_job',
        {
          'job_ids': ['B'],
        },
      ],
    ]);
    expect(snackBars.shown, isEmpty);
  });

  testWidgets('a running queue can be paused', (tester) async {
    await open(tester);

    expect(find.text('Start Queue'), findsNothing);
    await tester.tap(find.text('Pause Queue'));
    await tester.pumpAndSettle();

    expect(requests(), [
      ['server.job_queue.pause', null],
    ]);
  });

  testWidgets('a paused queue can be started', (tester) async {
    await open(tester, state: 'paused');

    expect(find.text('2 jobs · Paused'), findsOneWidget);
    expect(find.text('Pause Queue'), findsNothing);
    await tester.tap(find.text('Start Queue'));
    await tester.pumpAndSettle();

    expect(requests(), [
      ['server.job_queue.start', null],
    ]);
  });

  testWidgets('clearing the queue asks first', (tester) async {
    await open(tester, dialogResponse: DialogResponse.confirmed());

    await tester.tap(find.text('Clear Queue'));
    await tester.pumpAndSettle();

    expect(dialogs.confirms, ['Clear Queue']);
    expect(requests(), [
      [
        'server.job_queue.delete_job',
        {'all': true},
      ],
    ]);
  });

  testWidgets('declining keeps the queue', (tester) async {
    await open(tester, dialogResponse: DialogResponse.aborted());

    await tester.tap(find.text('Clear Queue'));
    await tester.pumpAndSettle();

    expect(dialogs.confirms, ['Clear Queue']);
    expect(requests(), isEmpty);
  });
}
