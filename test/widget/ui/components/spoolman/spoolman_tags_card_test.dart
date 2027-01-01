/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:common/service/ui/dialog_service_interface.dart';
import 'package:common/service/ui/snackbar_service_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/spoolman/dto/get_filament.dart';
import 'package:mobileraker_pro/spoolman/dto/get_spool.dart';
import 'package:mobileraker_pro/spoolman/dto/spoolman_dto_mixin.dart';
import 'package:mobileraker_pro/spoolman/dto/spoolman_tag.dart';
import 'package:mobileraker_pro/spoolman/nfc/nfc_tag_reader.dart';
import 'package:mobileraker_pro/spoolman/nfc/spoolman_tag_content.dart';
import 'package:mobileraker_pro/spoolman/service/spoolman_service.dart';
import 'package:mobileraker_pro/spoolman/ui/spoolman_tags_card.dart';
import 'package:test_support/test_support.dart';

import '../../../../helpers/fake_spoolman.dart';

// Covers the NFC tags card of the mobileraker_pro package this app is built with.
void main() {
  setUpWidgetTests();

  final machine = Fixtures.machine();
  final filament = SpoolmanFixtures.filament(10, 'Galaxy Black', vendor: SpoolmanFixtures.vendor(1, 'Prusament'));
  final linkedTag = SpoolmanTag(uid: '04A1B2C3', format: 'ntag', added: DateTime(2026, 12, 24));

  /// A spool of a Spoolman with tags (v0.27.0+)
  final spool = SpoolmanFixtures.spool(7, filament).copyWith(tags: const []);
  final otherSpool = SpoolmanFixtures.spool(3, filament);
  const spoolContent = SpoolmanTagContent(spoolId: 7, filamentId: 10);

  late _Spoolman service;
  late FakeSnackBarService snackBars;
  late FakeDialogService dialogs;

  Future<void> pumpCard(
    WidgetTester tester,
    SpoolmanIdentifiableDtoMixin entity,
    NfcTagReader reader, {
    bool confirm = true,
  }) async {
    snackBars = FakeSnackBarService();
    dialogs = FakeDialogService(response: confirm ? DialogResponse.confirmed() : DialogResponse.aborted());
    await tester.pumpApp(
      SingleChildScrollView(child: SpoolmanTagsCard(machineUUID: machine.uuid, entity: entity)),
      overrides: [
        ...uiServiceOverrides(snackBars: snackBars, dialogs: dialogs),
        spoolmanServiceProvider(machine.uuid).overrideWithValue(service),
        nfcTagReaderProvider.overrideWithValue(reader),
      ],
    );
    await tester.pumpAndSettle();
  }

  Future<void> link(WidgetTester tester) async {
    await tester.tap(find.text('Link Tag'));
    await tester.pumpAndSettle();
  }

  setUp(() => service = _Spoolman());

  group('shown', () {
    testWidgets('lists the linked tags with the day they were linked', (tester) async {
      await pumpCard(tester, spool.copyWith(tags: [linkedTag]), _Writer());

      expect(find.text('NFC Tags'), findsOneWidget);
      expect(find.text('04:A1:B2:C3'), findsOneWidget);
      expect(find.text('Linked Dec 24, 2026 · ntag'), findsOneWidget);
      expect(find.text('Link Tag'), findsOneWidget);
      await tester.unmountApp();
    });

    testWidgets('explains tags while none is linked', (tester) async {
      await pumpCard(tester, spool, _Writer());

      expect(find.textContaining('No tag linked yet.'), findsOneWidget);
      await tester.unmountApp();
    });

    testWidgets('a phone without NFC shows the tags, but can not link one', (tester) async {
      await pumpCard(tester, spool.copyWith(tags: [linkedTag]), _Reader(nfc: NfcState.unsupported));

      expect(find.text('04:A1:B2:C3'), findsOneWidget);
      expect(find.text('Link Tag'), findsNothing);
      await tester.unmountApp();
    });

    testWidgets('is hidden without tags on a phone without NFC', (tester) async {
      await pumpCard(tester, spool, _Reader(nfc: NfcState.unsupported));

      expect(find.byType(Card), findsNothing);
      await tester.unmountApp();
    });

    testWidgets('is hidden if Spoolman knows no tags yet', (tester) async {
      await pumpCard(tester, SpoolmanFixtures.spool(7, filament), _Writer());

      expect(find.byType(Card), findsNothing);
      await tester.unmountApp();
    });
  });

  group('link', () {
    testWidgets('links the tag to the spool and writes the spool on it', (tester) async {
      final writer = _Writer(tag: ScannedTag('04:a1:b2:c3', 'ntag'));
      await pumpCard(tester, spool, writer);

      await link(tester);

      expect(service.calls, ['link spool 7 04A1B2C3 ntag']);
      expect(writer.written, [('04A1B2C3', spoolContent)]);
      expect(writer.finished, isTrue);
      expect(snackBars.shown.single.title, 'Tag linked and written');
      expect(find.byType(AlertDialog), findsNothing);
      await tester.unmountApp();
    });

    testWidgets('a tag of a filament only says the filament', (tester) async {
      final writer = _Writer(tag: ScannedTag('CAFE'));
      await pumpCard(tester, filament.copyWith(tags: const []), writer);

      await link(tester);

      expect(service.calls, ['link filament 10 CAFE null']);
      expect(writer.written, [('CAFE', const SpoolmanTagContent(filamentId: 10))]);
      await tester.unmountApp();
    });

    testWidgets('a tag that already says the spool is not written again', (tester) async {
      final writer = _Writer(tag: ScannedTag('04A1B2C3', 'ntag', spoolContent));
      await pumpCard(tester, spool, writer);

      await link(tester);

      expect(service.calls, ['link spool 7 04A1B2C3 ntag']);
      expect(writer.written, isEmpty);
      expect(snackBars.shown.single.title, 'Tag linked');
      await tester.unmountApp();
    });

    testWidgets('a reader that can not write only links', (tester) async {
      await pumpCard(tester, spool, _Reader(tag: ScannedTag('04A1B2C3')));

      await link(tester);

      expect(service.calls, ['link spool 7 04A1B2C3 null']);
      expect(snackBars.shown.single.title, 'Tag linked');
      await tester.unmountApp();
    });

    testWidgets('a tag that can not be written stays linked, with the reason', (tester) async {
      final writer = _Writer(tag: ScannedTag('04A1B2C3'), error: NfcTagWriteError.readOnly);
      await pumpCard(tester, spool, writer);

      await link(tester);

      expect(service.calls, ['link spool 7 04A1B2C3 null']);
      expect(snackBars.shown.single.type, SnackbarType.warning);
      expect(snackBars.shown.single.title, 'Tag linked');
      expect(snackBars.shown.single.message, 'Nothing was written on the tag: the tag is write protected');
      await tester.unmountApp();
    });

    testWidgets('asks for the tag again if it was moved away before it was written', (tester) async {
      final writer = _Writer(tag: ScannedTag('04A1B2C3'), heldAgain: Completer());
      await pumpCard(tester, spool, writer);

      await link(tester);

      expect(find.text('Hold the same tag to your phone again to write it.'), findsOneWidget);
      expect(service.calls, ['link spool 7 04A1B2C3 null'], reason: 'already linked');

      writer.heldAgain!.complete(true);
      await tester.pumpAndSettle();

      expect(writer.written, [('04A1B2C3', spoolContent)]);
      expect(snackBars.shown.single.title, 'Tag linked and written');
      await tester.unmountApp();
    });

    testWidgets('giving up on writing keeps the link', (tester) async {
      final writer = _Writer(tag: ScannedTag('04A1B2C3'), heldAgain: Completer());
      await pumpCard(tester, spool, writer);
      await link(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(writer.written, isEmpty);
      expect(snackBars.shown.single.title, 'Tag linked');
      expect(find.byType(AlertDialog), findsNothing);
      await tester.unmountApp();
    });

    testWidgets('a tag of another spool is moved after asking', (tester) async {
      service.holder = otherSpool;
      final writer = _Writer(tag: ScannedTag('04A1B2C3', 'ntag'));
      await pumpCard(tester, spool, writer);

      await link(tester);

      expect(dialogs.confirms, ['Tag already in use']);
      expect(service.calls, [
        'link spool 7 04A1B2C3 ntag',
        'unlink spool 3 04A1B2C3',
        'link spool 7 04A1B2C3 ntag',
      ]);
      expect(writer.written, [('04A1B2C3', spoolContent)]);
      expect(snackBars.shown.single.title, 'Tag linked and written');
      await tester.unmountApp();
    });

    testWidgets('a tag of another spool stays there if the user says so, nothing is written', (tester) async {
      service.holder = otherSpool;
      final writer = _Writer(tag: ScannedTag('04A1B2C3', 'ntag'));
      await pumpCard(tester, spool, writer, confirm: false);

      await link(tester);

      expect(service.calls, ['link spool 7 04A1B2C3 ntag']);
      expect(writer.written, isEmpty);
      expect(snackBars.shown, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.unmountApp();
    });

    testWidgets('waits for a tag, cancelling changes nothing', (tester) async {
      final writer = _Writer();
      await pumpCard(tester, spool, writer);

      await link(tester);
      expect(find.text('Scan a Tag'), findsOneWidget);
      expect(find.text('Hold the tag to the back of your phone.'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(writer.finished, isTrue);
      expect(service.calls, isEmpty);
      expect(snackBars.shown, isEmpty);
      await tester.unmountApp();
    });

    testWidgets('says so if NFC is turned off', (tester) async {
      final writer = _Writer(tag: ScannedTag('04A1B2C3'));
      await pumpCard(tester, spool, writer);
      writer.nfc = NfcState.disabled;

      await link(tester);

      expect(find.textContaining('NFC is turned off'), findsOneWidget);
      expect(service.calls, isEmpty);
      await tester.unmountApp();
    });

    testWidgets('shows why the tag could not be linked', (tester) async {
      service.error = Exception('Spoolman not reachable');
      final writer = _Writer(tag: ScannedTag('04A1B2C3'));
      await pumpCard(tester, spool, writer);

      await link(tester);

      expect(writer.written, isEmpty);
      expect(snackBars.shown.single.type, SnackbarType.error);
      expect(snackBars.shown.single.message, contains('Spoolman not reachable'));
      expect(find.byType(AlertDialog), findsNothing);
      await tester.unmountApp();
    });
  });

  group('unlink', () {
    testWidgets('takes the tag off the spool after asking', (tester) async {
      await pumpCard(tester, spool.copyWith(tags: [linkedTag]), _Writer());

      await tester.tap(find.byTooltip('Unlink'));
      await tester.pumpAndSettle();

      expect(dialogs.confirms, ['Unlink tag?']);
      expect(service.calls, ['unlink spool 7 04A1B2C3']);
      expect(snackBars.shown.single.title, 'Tag unlinked');
      await tester.unmountApp();
    });

    testWidgets('keeps the tag if the user says so', (tester) async {
      await pumpCard(tester, spool.copyWith(tags: [linkedTag]), _Writer(), confirm: false);

      await tester.tap(find.byTooltip('Unlink'));
      await tester.pumpAndSettle();

      expect(service.calls, isEmpty);
      expect(snackBars.shown, isEmpty);
      await tester.unmountApp();
    });
  });
}

/// A phone that reads [tag], or waits for one until the read is ended.
class _Reader implements NfcTagReader {
  _Reader({this.nfc = NfcState.available, this.tag});

  NfcState nfc;
  final ScannedTag? tag;
  bool finished = false;
  Completer<ScannedTag?>? _waiting;

  @override
  Future<NfcState> state() async => nfc;

  @override
  Future<ScannedTag?> read({required String iosAlertMessage}) async =>
      tag ?? await (_waiting = Completer<ScannedTag?>()).future;

  @override
  Future<void> finish({String? iosAlertMessage, String? iosErrorMessage}) async {
    finished = true;
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete(null);
  }
}

/// A phone that also writes tags. With [heldAgain] the tag is gone after the read: the write waits for it.
class _Writer extends _Reader implements NfcTagWriter {
  _Writer({super.tag, this.error, this.heldAgain});

  final NfcTagWriteError? error;
  final Completer<bool>? heldAgain;
  final List<(String, SpoolmanTagContent)> written = [];

  @override
  Future<bool> write(
    String uid,
    SpoolmanTagContent content, {
    required String iosAlertMessage,
    void Function()? onWaitingForTag,
  }) async {
    if (error != null) throw NfcTagWriteException(error!);
    if (heldAgain != null) {
      onWaitingForTag?.call();
      if (!await heldAgain!.future) return false;
    }
    written.add((uid, content));
    return true;
  }

  @override
  Future<void> finish({String? iosAlertMessage, String? iosErrorMessage}) async {
    await super.finish(iosAlertMessage: iosAlertMessage, iosErrorMessage: iosErrorMessage);
    if (heldAgain != null && !heldAgain!.isCompleted) heldAgain!.complete(false);
  }
}

/// A Spoolman whose tags belong to the [holder], if there is one: linking them to something else is a conflict.
class _Spoolman extends Fake implements SpoolmanService {
  SpoolmanIdentifiableDtoMixin? holder;
  Object? error;

  /// `link spool 7 04A1B2C3 ntag`, `unlink spool 3 04A1B2C3`
  final List<String> calls = [];

  static String _name(SpoolmanIdentifiableDtoMixin entity) => '${entity is GetSpool ? 'spool' : 'filament'} ${entity.id}';

  @override
  Future<SpoolmanTag> linkTag(SpoolmanIdentifiableDtoMixin entity, String uid, {String? format}) async {
    if (error != null) throw error!;
    calls.add('link ${_name(entity)} $uid $format');
    if (holder != null && _name(holder!) != _name(entity)) {
      throw const SpoolmanException('Tag is already linked', statusCode: 409);
    }
    holder = entity;
    return SpoolmanTag(uid: uid, format: format, added: DateTime(2027));
  }

  @override
  Future<void> unlinkTag(SpoolmanIdentifiableDtoMixin entity, String uid) async {
    calls.add('unlink ${_name(entity)} $uid');
    holder = null;
  }

  @override
  Future<List<GetSpool>> spoolsByTag(String uid) async => [if (holder case final GetSpool spool) spool];

  @override
  Future<List<GetFilament>> filamentsByTag(String uid) async => [if (holder case final GetFilament filament) filament];
}
