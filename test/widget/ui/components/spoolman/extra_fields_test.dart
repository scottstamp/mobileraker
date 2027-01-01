/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/spoolman/dto/get_extra_field.dart';
import 'package:mobileraker_pro/spoolman/dto/spoolman_entity_type_enum.dart';
import 'package:mobileraker_pro/spoolman/dto/spoolman_extra_type_enum.dart';
import 'package:mobileraker_pro/spoolman/service/spoolman_service.dart';
import 'package:mobileraker_pro/spoolman/ui/extra_fields_form.dart';
import 'package:mobileraker_pro/spoolman/ui/extra_fields_view.dart';
import 'package:test_support/test_support.dart';

// Covers the extra fields of the mobileraker_pro package this app is built with.
// Spoolman replaces all extra values of an entity with the ones of an update, so the form must not lose any.
void main() {
  setUpWidgetTests();

  final machine = Fixtures.machine();
  const type = SpoolmanEntityType.spool;

  GetExtraField field(
    String key,
    SpoolmanExtraType fieldType, {
    String? unit,
    String? defaultValue,
    List<String>? choices,
    bool? multiChoice,
    int order = 0,
  }) => GetExtraField(
    key: key,
    name: 'Field $key',
    fieldType: fieldType,
    entityType: type,
    order: order,
    unit: unit,
    defaultValue: defaultValue,
    choices: choices,
    multiChoice: multiChoice,
  );

  final uid = field('batch_code', SpoolmanExtraType.text, defaultValue: '""');
  final dried = field('dried', SpoolmanExtraType.boolean);
  final nozzle = field('nozzle', SpoolmanExtraType.float, unit: 'mm');
  final finish = field('finish', SpoolmanExtraType.choice, choices: ['Matte', 'Silk']);
  final temps = field('temps', SpoolmanExtraType.integerRange, unit: '°C');

  final formKey = GlobalKey<FormBuilderState>();

  /// Without [fields] Spoolman does not answer, so they are never known.
  Future<void> pumpForm(WidgetTester tester, {List<GetExtraField>? fields, Map<String, String>? values}) async {
    await tester.pumpApp(
      SingleChildScrollView(
        child: FormBuilder(
          key: formKey,
          child: ExtraFieldsFormSection(
            machineUUID: machine.uuid,
            type: type,
            extraValues: values,
            header: const Text('Extra Fields'),
          ),
        ),
      ),
      overrides: [
        spoolmanExtraFieldsProvider(
          machine.uuid,
          type,
        ).overrideWith((ref) async => fields ?? (throw Exception('Spoolman not reachable'))),
      ],
    );
    await tester.pumpAndSettle();
  }

  Map<String, String> extras() {
    formKey.currentState!.save();
    return formKey.currentState!.value.extractExtraFields();
  }

  group('form', () {
    testWidgets('untouched values stay what Spoolman stored, to the letter', (tester) async {
      // Spoolman itself would write the float as 0.4 and the range with a space
      const values = {'batch_code': '"B7-2291"', 'nozzle': '0.40', 'temps': '[200,220]', 'dried': 'false'};
      await pumpForm(tester, fields: [uid, dried, nozzle, temps], values: values);

      expect(find.text('Extra Fields'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'B7-2291'), findsOneWidget);
      expect(extras(), values);
      await tester.unmountApp();
    });

    testWidgets('a field without a value stays without one', (tester) async {
      await pumpForm(tester, fields: [uid, dried, nozzle, finish, temps], values: const {});

      expect(extras(), isEmpty);
      await tester.unmountApp();
    });

    testWidgets('values are kept while the fields are not known', (tester) async {
      const values = {'batch_code': '"B7-2291"'};
      await pumpForm(tester, values: values);

      expect(find.text('Extra Fields'), findsNothing);
      expect(extras(), values);
      await tester.unmountApp();
    });

    testWidgets('a value whose field is gone is kept', (tester) async {
      const values = {'batch_code': '"B7-2291"', 'removed': '"still here"'};
      await pumpForm(tester, fields: [uid], values: values);

      expect(extras(), values);
      await tester.unmountApp();
    });

    testWidgets('a changed text is stored as JSON, an emptied one is removed', (tester) async {
      await pumpForm(tester, fields: [uid, nozzle], values: const {'batch_code': '"A"', 'nozzle': '0.4'});

      await tester.enterText(find.widgetWithText(TextField, 'A'), 'B "quoted"');
      expect(extras(), {'batch_code': r'"B \"quoted\""', 'nozzle': '0.4'});

      await tester.enterText(find.widgetWithText(TextField, 'B "quoted"'), '');
      expect(extras(), {'nozzle': '0.4'});
      await tester.unmountApp();
    });

    testWidgets('numbers, ranges, switches and choices are stored as JSON', (tester) async {
      await pumpForm(tester, fields: [dried, nozzle, finish, temps], values: const {});

      await tester.enterText(find.widgetWithText(TextField, 'Field nozzle'), '0,6');
      await tester.tap(find.byType(Switch));
      await tester.enterText(find.widgetWithText(TextField, 'Field temps'), '200');
      await tester.pumpAndSettle();
      expect(extras(), {'nozzle': '0.6', 'dried': 'true', 'temps': '[200,null]'});

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Silk').last);
      await tester.pumpAndSettle();
      expect(extras()['finish'], '"Silk"');
      await tester.unmountApp();
    });

    testWidgets('a new entity starts with the defaults of the fields', (tester) async {
      await pumpForm(tester, fields: [field('note', SpoolmanExtraType.text, defaultValue: '"new"'), nozzle]);

      expect(find.widgetWithText(TextField, 'new'), findsOneWidget);
      expect(extras(), {'note': '"new"'});
      await tester.unmountApp();
    });

    testWidgets('shows nothing without extra fields', (tester) async {
      await pumpForm(tester, fields: [], values: const {});

      expect(find.text('Extra Fields'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      await tester.unmountApp();
    });
  });

  group('view', () {
    Future<void> pumpView(WidgetTester tester, List<GetExtraField> fields, Map<String, String>? values) async {
      await tester.pumpApp(
        ExtraFieldsView(machineUUID: machine.uuid, type: type, extra: values),
        overrides: [spoolmanExtraFieldsProvider(machine.uuid, type).overrideWith((ref) async => fields)],
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the values of the fields with their unit', (tester) async {
      await pumpView(
        tester,
        [uid, nozzle, temps, finish, dried],
        const {'batch_code': '"B7-2291"', 'nozzle': '0.4', 'temps': '[200, 220]', 'finish': '"Silk"'},
      );

      expect(find.text('Field batch_code'), findsOneWidget);
      expect(find.text('B7-2291'), findsOneWidget);
      expect(find.text('0.4 mm'), findsOneWidget);
      expect(find.text('200 – 220 °C'), findsOneWidget);
      expect(find.text('Silk'), findsOneWidget);
      // No value
      expect(find.text('Field dried'), findsOneWidget);
      expect(find.text('–'), findsOneWidget);
      await tester.unmountApp();
    });

    testWidgets('shows nothing without extra fields', (tester) async {
      await pumpView(tester, const [], const {'batch_code': '"B7-2291"'});

      expect(find.byType(Text), findsNothing);
      await tester.unmountApp();
    });
  });
}
