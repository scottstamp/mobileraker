/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:common/data/model/file_operation.dart';
import 'package:common/service/moonraker/file_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mobileraker_pro/gcode_preview/data/model/gcode_structure.dart';
import 'package:mobileraker_pro/gcode_preview/gcode_parser.dart';
import 'package:mobileraker_pro/gcode_preview/providers.dart';
import 'package:test_support/test_support.dart';

// Covers how the mobileraker_pro package this app is built with loads a G-code file for its preview.
void main() {
  final machine = Fixtures.machine();
  final file = Fixtures.gcode('cube.gcode');

  setUpAll(setUpTestLogger);

  late Directory dir;
  late _Files files;
  late List<num?> progress;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('gcode_provider_test');
    final local = File('${dir.path}/cube.gcode');
    await local.writeAsString(';LAYER_CHANGE\nG1 Z0.2\nG1 X10 Y10 E1\n;LAYER_CHANGE\nG1 Z0.4\nG1 X20 Y20 E2\n');
    files = _Files(local);
    progress = [];
  });
  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  /// Parses on the spot, reporting half and all of the file.
  Future<GCodeStructure> parser(String path, {void Function(double progress)? onProgress}) async {
    onProgress?.call(0.5);
    final structure = (GCodeParser()..add(utf8.encode(await File(path).readAsString()))).finish();
    onProgress?.call(1);
    return structure;
  }

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        fileServiceProvider(machine.uuid).overrideWithValue(files),
        gcodeFileParserProvider.overrideWithValue(parser),
      ],
    );
    addTearDown(c.dispose);
    c.listen(gcodeStructureProvider(machine.uuid, file), (_, next) {
      if (next.isLoading) progress.add(next.progress);
    }, fireImmediately: true);
    return c;
  }

  test('downloads the file, parses it and reports both as one progress', () async {
    final c = container();

    final structure = await c.read(gcodeStructureProvider(machine.uuid, file).future);

    expect(structure.layers, hasLength(2));
    expect(structure.moves.length, 2);
    expect(files.requests.single, (path: file.absolutPath, overwrite: true));
    // The download is the first half, the parsing the second
    expect(progress, containsAllInOrder([0.25, 0.5, 0.75, 1.0]));
    expect(progress.whereType<num>(), orderedEquals([...progress.whereType<num>()]..sort()), reason: 'only goes up');
  });

  test('the downloaded copy is removed once it is parsed', () async {
    final c = container();

    await c.read(gcodeStructureProvider(machine.uuid, file).future);

    expect(files.local.existsSync(), isFalse);
  });

  test('a failed download is the error, it is not tried again on its own', () async {
    files.error = Exception('Connection lost');
    final c = container();

    await expectLater(c.read(gcodeStructureProvider(machine.uuid, file).future), throwsException);
    await pumpEventQueue();

    expect(files.requests, hasLength(1));
  });

  test('a canceled download is an error', () async {
    files.canceled = true;
    final c = container();

    await expectLater(c.read(gcodeStructureProvider(machine.uuid, file).future), throwsA(anything));
  });

  test('leaving the preview cancels the download', () async {
    files.hold = Completer();
    final c = container();
    await pumpEventQueue();
    expect(files.cancelToken?.isCancelled, isFalse);

    c.dispose();

    expect(files.cancelToken?.isCancelled, isTrue);

    // Even if the download still completes, the file is not parsed for nobody
    files.hold!.complete();
    await pumpEventQueue();
    expect(files.local.existsSync(), isTrue, reason: 'only a parsed file is removed');
  });
}

/// The files of a machine: answers a download with half of it, then the [local] copy.
class _Files extends Fake implements FileService {
  _Files(this.local);

  final File local;
  final List<({String path, bool overwrite})> requests = [];
  Object? error;
  bool canceled = false;

  /// The download only goes on once this completes
  Completer<void>? hold;
  CancelToken? cancelToken;

  @override
  Stream<FileOperation> downloadFile({
    required String filePath,
    int? expectedFileSize,
    bool overWriteLocal = false,
    CancelToken? cancelToken,
  }) async* {
    requests.add((path: filePath, overwrite: overWriteLocal));
    this.cancelToken = cancelToken;
    if (error != null) throw error!;
    yield FileOperationProgress(0.5);
    await hold?.future;
    if (canceled) {
      yield FileOperationCanceled();
      return;
    }
    yield FileOperationProgress(1);
    yield FileDownloadComplete(local);
  }
}
