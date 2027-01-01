/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:common/data/dto/job_queue/job_queue_status.dart';
import 'package:common/exceptions/mobileraker_exception.dart';
import 'package:common/network/jrpc_client_provider.dart';
import 'package:common/network/json_rpc_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mobileraker_pro/job_queue/service/job_queue_service.dart';
import 'package:test_support/test_support.dart';

// Covers the job queue of the mobileraker_pro package this app is built with.
void main() {
  final machine = Fixtures.machine();

  Map<String, dynamic> job(String id, String filename) => {
    'filename': filename,
    'job_id': id,
    'time_added': 1636151050.7666452,
    'time_in_queue': 21.89,
  };

  Map<String, dynamic> queue(List<Map<String, dynamic>> jobs, [String state = 'ready']) => {
    'queued_jobs': jobs,
    'queue_state': state,
  };

  setUpAll(setUpTestLogger);

  /// Method and params of the calls. Records of them can not be compared, as maps are only equal to themselves.
  List<List<Object?>> sent(FakeJsonRpcClient rpc) => [
    for (final call in rpc.calls) [call.method, call.params],
  ];

  group('JobQueueService', () {
    late FakeJsonRpcClient rpc;
    late JobQueueService service;

    setUp(() {
      rpc = FakeJsonRpcClient(
        responses: {
          for (final method in ['status', 'post_job', 'delete_job', 'pause', 'start'])
            'server.job_queue.$method': (_) => queue([job('A', 'benchy.gcode')], 'paused'),
        },
      );
      service = JobQueueService(rpc);
    });

    test('reads the queue', () async {
      final status = await service.queueStatus();

      expect(sent(rpc), [
        ['server.job_queue.status', null],
      ]);
      expect(status.queueState, QueueState.paused);
      expect(status.queuedJobs.single.jobId, 'A');
      expect(status.queuedJobs.single.filename, 'benchy.gcode');
    });

    test('adds jobs to the queue', () async {
      await service.enqueueJob('benchy.gcode');
      await service.enqueueJobs(['a.gcode', 'sub/b.gcode'], true);

      expect(sent(rpc), [
        [
          'server.job_queue.post_job',
          {
            'filenames': ['benchy.gcode'],
            'reset': false,
          },
        ],
        [
          'server.job_queue.post_job',
          {
            'filenames': ['a.gcode', 'sub/b.gcode'],
            'reset': true,
          },
        ],
      ]);
    });

    test('removes jobs from the queue', () async {
      await service.dequeueJob('A');
      await service.dequeueJobs(['B', 'C']);
      await service.clearQueue();

      expect(sent(rpc), [
        [
          'server.job_queue.delete_job',
          {
            'job_ids': ['A'],
          },
        ],
        [
          'server.job_queue.delete_job',
          {
            'job_ids': ['B', 'C'],
          },
        ],
        [
          'server.job_queue.delete_job',
          {'all': true},
        ],
      ]);
    });

    test('pauses and starts the queue', () async {
      await service.pauseQueue();
      await service.startQueue();

      expect(rpc.methods, ['server.job_queue.pause', 'server.job_queue.start']);
    });

    test('a failed request is a MobilerakerException', () async {
      final failing = JobQueueService(_FailingClient());

      await expectLater(failing.startQueue(), throwsA(isA<MobilerakerException>()));
    });
  });

  group('jobQueueProvider', () {
    late FakeJsonRpcClient rpc;
    late StreamController<Map<String, dynamic>> notifications;

    ProviderContainer container({List<String> components = const ['job_queue'], bool connected = true}) {
      rpc = FakeJsonRpcClient(
        responses: {
          'server.job_queue.status': (_) => queue([job('A', 'benchy.gcode'), job('B', 'sub/cube.gcode')]),
        },
      );
      // Broadcast: closing a controller that was never listened to would never complete
      notifications = StreamController<Map<String, dynamic>>.broadcast();
      addTearDown(notifications.close);
      final c = ProviderContainer.test(
        overrides: [
          ...connectedMachineOverrides(
            machine,
            client: rpc,
            klipper: Fixtures.klipper(components: components),
            clientState: connected ? ClientState.connected : ClientState.disconnected,
          ),
          jrpcMethodEventProvider(
            machine.uuid,
            'notify_job_queue_changed',
          ).overrideWith((ref) => notifications.stream),
        ],
      );
      c.listen(jobQueueProvider(machine.uuid), (_, _) {});
      return c;
    }

    Map<String, dynamic> notification(String action, String state, [List<Map<String, dynamic>>? jobs]) => {
      'jsonrpc': '2.0',
      'method': 'notify_job_queue_changed',
      'params': [
        {'action': action, 'updated_queue': jobs, 'queue_state': state},
      ],
    };

    List<String> jobIds(ProviderContainer c) => [
      for (final job in c.read(jobQueueProvider(machine.uuid)).requireValue.queuedJobs) job.jobId,
    ];

    test('holds the queue of Moonraker', () async {
      final c = container();

      final status = await c.read(jobQueueProvider(machine.uuid).future);

      expect(rpc.methods, ['server.job_queue.status']);
      expect([for (final job in status.queuedJobs) job.jobId], ['A', 'B']);
      expect(status.queueState, QueueState.ready);
    });

    test('is an empty queue if Moonraker has no job queue, without asking for it', () async {
      final c = container(components: const ['history']);

      final status = await c.read(jobQueueProvider(machine.uuid).future);

      expect(status.queuedJobs, isEmpty);
      expect(rpc.calls, isEmpty);
    });

    test('is an empty queue while the machine is not connected', () async {
      final c = container(connected: false);

      final status = await c.read(jobQueueProvider(machine.uuid).future);

      expect(status.queuedJobs, isEmpty);
      expect(rpc.calls, isEmpty);
    });

    test('follows the notifications of Moonraker', () async {
      final c = container();
      await c.read(jobQueueProvider(machine.uuid).future);

      notifications.add(notification('jobs_removed', 'ready', [job('B', 'sub/cube.gcode')]));
      await pumpEventQueue();

      expect(jobIds(c), ['B']);
      expect(rpc.methods, ['server.job_queue.status'], reason: 'not fetched again');
    });

    test('a state change keeps the jobs, as it comes without them', () async {
      final c = container();
      await c.read(jobQueueProvider(machine.uuid).future);

      notifications.add(notification('state_changed', 'paused'));
      await pumpEventQueue();

      expect(jobIds(c), ['A', 'B']);
      expect(c.read(jobQueueProvider(machine.uuid)).requireValue.queueState, QueueState.paused);
    });

    test('a notification that can not be read is ignored', () async {
      final c = container();
      await c.read(jobQueueProvider(machine.uuid).future);

      notifications.add({'method': 'notify_job_queue_changed', 'params': []});
      await pumpEventQueue();

      expect(jobIds(c), ['A', 'B']);
      expect(c.read(jobQueueProvider(machine.uuid)).hasError, isFalse);
    });
  });
}

class _FailingClient extends FakeJsonRpcClient {
  @override
  Future<Never> sendJRpcMethod(String method, {dynamic params, Duration? timeout}) async =>
      throw JRpcError(400, 'Queue is not available');
}
