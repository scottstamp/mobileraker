/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/data/dto/pagination_result.dart';
import 'package:common/service/ui/bottom_sheet_service_interface.dart';
import 'package:common/service/ui/dialog_service_interface.dart';
import 'package:common/service/ui/snackbar_service_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/service/ui/pro_sheet_type.dart';
import 'package:mobileraker_pro/spoolman/dto/get_filament.dart';
import 'package:mobileraker_pro/spoolman/dto/get_spool.dart';
import 'package:mobileraker_pro/spoolman/nfc/nfc_tag_reader.dart';
import 'package:mobileraker_pro/spoolman/nfc/spoolman_tag_content.dart';
import 'package:mobileraker_pro/spoolman/service/spoolman_service.dart';
import 'package:mobileraker_pro/spoolman/spoolman_server_info.dart';
import 'package:mobileraker_pro/spoolman/ui/select_spoolman_sheet.dart';
import 'package:test_support/test_support.dart';

import '../../../../helpers/fake_spoolman.dart';
import '../../../../helpers/sheet_router.dart';

// Covers the tags the mobileraker_pro package this app is built with writes itself: a tag that Spoolman has no link
// for is taken by the spool or filament written on it.
void main() {
  setUpWidgetTests();

  final machine = Fixtures.machine();
  final black = SpoolmanFixtures.filament(10, 'Galaxy Black', vendor: SpoolmanFixtures.vendor(1, 'Prusament'));
  final spools = [for (final id in [1, 2, 3]) SpoolmanFixtures.spool(id, black)];

  late _Spoolman service;

  Future<void> scan(WidgetTester tester, ScannedTag tag) async {
    await tester.openSheet(
      BottomSheetConfig(type: ProSheetType.selectSpoolman, data: machine.uuid),
      overrides: [
        snackBarServiceProvider.overrideWithValue(FakeSnackBarService()),
        dialogServiceProvider.overrideWithValue(FakeDialogService()),
        spoolmanServiceProvider(machine.uuid).overrideWithValue(service),
        spoolListProvider(machine.uuid).overrideWith((ref) async => PaginationResult(spools, spools.length, 0, 1000)),
        activeSpoolProvider(machine.uuid).overrideWith(() => _NoActiveSpool()),
        spoolmanServerInfoProvider(machine.uuid).overrideWith(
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
        nfcTagReaderProvider.overrideWithValue(_Reader(tag)),
      ],
    );
    await tester.tap(find.byIcon(Icons.nfc));
    await tester.pumpAndSettle();
  }

  List<int> ids(WidgetTester tester) => [
    for (final tile in tester.widgetList<SpoolTile>(find.byType(SpoolTile))) tile.spool.id,
  ];

  setUp(() => service = _Spoolman(spools, [black]));

  testWidgets('a tag without a link is taken by the spool written on it', (tester) async {
    await scan(tester, ScannedTag('04A1B2C3', 'ntag', const SpoolmanTagContent(spoolId: 3, filamentId: 10)));

    expect(ids(tester), [3]);
    expect(find.text('Set Active'), findsOneWidget);
  });

  testWidgets('the link of Spoolman wins over what is written on the tag', (tester) async {
    service.linkedSpool = 2;

    await scan(tester, ScannedTag('04A1B2C3', 'ntag', const SpoolmanTagContent(spoolId: 3, filamentId: 10)));

    expect(ids(tester), [2]);
  });

  testWidgets('a tag that only says a filament offers the spools of it', (tester) async {
    await scan(tester, ScannedTag('04A1B2C3', 'ntag', const SpoolmanTagContent(filamentId: 10)));

    expect(find.textContaining('The tag belongs to the filament Prusament – Galaxy Black'), findsOneWidget);
    expect(ids(tester), [3, 2, 1]);
  });

  testWidgets('a spool that is gone falls back to the filament written on the tag', (tester) async {
    await scan(tester, ScannedTag('04A1B2C3', 'ntag', const SpoolmanTagContent(spoolId: 99, filamentId: 10)));

    expect(find.textContaining('The tag belongs to the filament Prusament – Galaxy Black'), findsOneWidget);
  });

  testWidgets('a tag about something Spoolman does not have is unknown', (tester) async {
    await scan(tester, ScannedTag('04A1B2C3', 'ntag', const SpoolmanTagContent(spoolId: 99, filamentId: 98)));

    expect(find.text('No spool or filament is linked to the tag 04:A1:B2:C3.'), findsOneWidget);
  });
}

class _Reader implements NfcTagReader {
  _Reader(this.tag);

  final ScannedTag tag;

  @override
  Future<NfcState> state() async => NfcState.available;

  @override
  Future<ScannedTag?> read({required String iosAlertMessage}) async => tag;

  @override
  Future<void> finish({String? iosAlertMessage, String? iosErrorMessage}) async {}
}

class _Spoolman extends Fake implements SpoolmanService {
  _Spoolman(this.spools, this.filaments);

  final List<GetSpool> spools;
  final List<GetFilament> filaments;

  /// The spool Spoolman has linked to the tag
  int? linkedSpool;

  @override
  Future<List<GetSpool>> spoolsByTag(String uid) async => spools.where((s) => s.id == linkedSpool).toList();

  @override
  Future<List<GetFilament>> filamentsByTag(String uid) async => [];

  @override
  Future<GetSpool?> spool(int id) async => spools.where((s) => s.id == id).firstOrNull;

  @override
  Future<GetFilament?> filament(int id) async => filaments.where((f) => f.id == id).firstOrNull;

  @override
  Future<PaginationResult<GetSpool>> spoolList({int? pageSize, int? page, Map<String, dynamic>? filter}) async {
    final items = spools.where((s) => filter?['filament.id'] == null || s.filament.id == filter!['filament.id']);
    return PaginationResult(items.toList(), items.length, 0, 1000);
  }
}

class _NoActiveSpool extends ActiveSpool {
  @override
  Stream<GetSpool?> build(String machineUUID) => Stream.value(null);
}
