/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/spoolman/nfc/nfc_tag_reader.dart';
import 'package:mobileraker_pro/spoolman/nfc/spoolman_tag_content.dart';

// Covers what the mobileraker_pro package this app is built with writes on NFC tags: the text record of nfc2klipper.
void main() {
  NdefRecord textRecord(String text, {String language = 'en'}) => NdefRecord(
    typeNameFormat: TypeNameFormat.wellKnown,
    type: Uint8List.fromList([0x54]),
    identifier: Uint8List(0),
    payload: Uint8List.fromList([language.length, ...ascii.encode(language), ...utf8.encode(text)]),
  );

  group('text', () {
    test('a spool is written with its filament', () {
      expect(const SpoolmanTagContent(spoolId: 23, filamentId: 14).text, 'SPOOL:23\nFILAMENT:14\n');
    });

    test('a filament is written alone', () {
      expect(const SpoolmanTagContent(filamentId: 14).text, 'FILAMENT:14\n');
    });
  });

  group('NDEF message', () {
    test('is one text record in English', () {
      final record = const SpoolmanTagContent(spoolId: 23, filamentId: 14).toNdefMessage().records.single;

      expect(record.typeNameFormat, TypeNameFormat.wellKnown);
      expect(record.type, [0x54], reason: 'T, a text record');
      expect(record.payload.first, 2, reason: 'UTF-8 and a language code of 2 bytes');
      expect(ascii.decode(record.payload.sublist(1, 3)), 'en');
      expect(utf8.decode(record.payload.sublist(3)), 'SPOOL:23\nFILAMENT:14\n');
    });

    test('fits an NTAG213 even with large IDs', () {
      final message = const SpoolmanTagContent(spoolId: 2147483647, filamentId: 2147483647).toNdefMessage();

      // The 144 bytes of an NTAG213 leave 137 for the message
      expect(message.encode().length, lessThan(60));
      expect(message.byteLength, message.encode().length);
    });

    test('is read back as it was written', () {
      const content = SpoolmanTagContent(spoolId: 23, filamentId: 14);

      expect(SpoolmanTagContent.fromNdefMessage(NdefMessage.decode(content.toNdefMessage().encode())), content);
    });

    test('text records are read whatever their language and whatever else is on the tag', () {
      final message = NdefMessage(
        records: [
          NdefRecord(
            typeNameFormat: TypeNameFormat.wellKnown,
            type: Uint8List.fromList([0x55]),
            identifier: Uint8List(0),
            payload: Uint8List.fromList([0x04, ...ascii.encode('example.com/SPOOL:99')]),
          ),
          textRecord('SPOOL:23\n', language: 'de-DE'),
          textRecord('FILAMENT:14\n'),
        ],
      );

      expect(SpoolmanTagContent.fromNdefMessage(message), const SpoolmanTagContent(spoolId: 23, filamentId: 14));
    });

    test('a text record in UTF-16 is read', () {
      final utf16 = [0xFE, 0xFF, for (final unit in 'SPOOL:7\n'.codeUnits) ...[unit >> 8, unit & 0xFF]];
      final message = NdefMessage(
        records: [
          NdefRecord(
            typeNameFormat: TypeNameFormat.wellKnown,
            type: Uint8List.fromList([0x54]),
            identifier: Uint8List(0),
            payload: Uint8List.fromList([0x80 | 2, ...ascii.encode('en'), ...utf16]),
          ),
        ],
      );

      expect(SpoolmanTagContent.fromNdefMessage(message), const SpoolmanTagContent(spoolId: 7));
    });

    test('a tag without a message, or with one about something else, says nothing', () {
      expect(SpoolmanTagContent.fromNdefMessage(null), isNull);
      expect(SpoolmanTagContent.fromNdefMessage(NdefMessage(records: [textRecord('Hello')])), isNull);
      expect(SpoolmanTagContent.fromNdefMessage(NdefMessage(records: [textRecord('')])), isNull);
    });
  });

  group('parse', () {
    // The cases of nfc2klipper
    for (final (texts, expected) in [
      (['SPOOL:23\nFILAMENT:14\n'], const SpoolmanTagContent(spoolId: 23, filamentId: 14)),
      (['SPOOL:23\n'], const SpoolmanTagContent(spoolId: 23)),
      (['FILAMENT:14\n'], const SpoolmanTagContent(filamentId: 14)),
      (['', 'SPOOL:23\nFILAMENT:14\n'], const SpoolmanTagContent(spoolId: 23, filamentId: 14)),
      (['SPOOL:23\n', 'FILAMENT:14\n'], const SpoolmanTagContent(spoolId: 23, filamentId: 14)),
      (['FILAMENT:14\r\nSPOOL:23'], const SpoolmanTagContent(spoolId: 23, filamentId: 14)),
      ([''], null),
      (['SPOOL:abc\n'], null),
      (['SPOOL:1:2\n'], null),
      (['spool:23\n'], null),
      (<String>[], null),
    ]) {
      test('$texts is $expected', () => expect(SpoolmanTagContent.parse(texts), expected));
    }
  });

  group('ScannedTag', () {
    test('spells the UID like Spoolman and shows it like tag readers', () {
      final tag = ScannedTag('04:a1-b2 c3', 'ntag');

      expect(tag.uid, '04A1B2C3');
      expect(tag.displayUid, '04:A1:B2:C3');
      expect(tag, ScannedTag('04A1B2C3', 'ntag'));
      expect(tag, isNot(ScannedTag('04A1B2C3', 'ntag', const SpoolmanTagContent(spoolId: 1))));
    });
  });
}
