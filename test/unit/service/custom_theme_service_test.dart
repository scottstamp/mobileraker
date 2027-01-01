/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:typed_data';

import 'package:common/ui/theme/theme_pack.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mobileraker_pro/custom_themes/data/model/custom_theme_config.dart';
import 'package:mobileraker_pro/custom_themes/data/model/custom_theme_pack.dart';
import 'package:mobileraker_pro/custom_themes/repository/custom_theme_repository_impl.dart';
import 'package:mobileraker_pro/custom_themes/service/custom_theme_service.dart';
import 'package:test_support/test_support.dart';

// Covers the local custom theme storage and theme building of the mobileraker_pro package this app is built with.
void main() {
  const red = 0xFFB21818;
  const teal = 0xFF18B2B2;
  const navy = 0xFF1E2A38;

  const ocean = CustomThemePack(uuid: 'p-ocean', name: 'Ocean', lightConfig: CustomThemeConfig(primaryColor: teal));
  const lava = CustomThemePack(
    uuid: 'p-lava',
    name: 'Lava',
    lightConfig: CustomThemeConfig(primaryColor: red),
    darkConfig: CustomThemeConfig(primaryColor: red, darkIsTrueBlack: true),
  );

  setUpAll(setUpTestLogger);

  group('CustomThemeRepositoryImpl', () {
    late Box<CustomThemePack> box;
    const repository = CustomThemeRepositoryImpl();

    setUp(() async {
      box = await Hive.openBox<CustomThemePack>(customThemePacksBoxName, bytes: Uint8List(0));
    });

    tearDown(() async {
      if (box.isOpen) await box.clear();
    });

    test('stores and removes packs', () async {
      await repository.save(ocean);
      await repository.save(lava);
      expect(await repository.findAll(), unorderedEquals([ocean, lava]));

      await repository.delete(ocean.uuid);
      expect(await repository.findAll(), [lava]);
    });

    test('saving replaces the pack with the same uuid and keeps its position', () async {
      await repository.save(ocean);
      await repository.save(lava);
      final before = [for (final pack in await repository.findAll()) pack.uuid];

      await repository.save(ocean.copyWith(name: 'Zzz, renamed'));

      final after = await repository.findAll();
      expect([for (final pack in after) pack.uuid], before);
      expect(after.firstWhere((pack) => pack.uuid == ocean.uuid).name, 'Zzz, renamed');
    });

    test('watchAll emits the stored packs and every change', () async {
      await repository.save(ocean);
      final emitted = <List<CustomThemePack>>[];
      final subscription = repository.watchAll().listen(emitted.add);
      addTearDown(subscription.cancel);
      await pumpEventQueue();
      expect(emitted, [
        [ocean],
      ]);

      await repository.delete(ocean.uuid);
      await pumpEventQueue();

      expect(emitted.last, isEmpty);
    });

    test('has no packs while the box is not open, and refuses to save', () async {
      await box.close();

      expect(repository.current, isEmpty);
      expect(await repository.findAll(), isEmpty);
      await expectLater(repository.save(ocean), throwsStateError);
    });

    test('the packs are available as themes right away', () async {
      await repository.save(ocean);
      final container = ProviderContainer.test();

      // Read synchronously, as the app does when it picks its theme on start
      final themes = container.read(customThemePacksAsThemePackProvider);

      expect([for (final theme in themes) theme.name], ['Ocean']);
    });
  });

  group('buildThemePack', () {
    ThemeData light(CustomThemeConfig config) =>
        buildThemePack(CustomThemePack(uuid: 'x', name: 'x', lightConfig: config)).lightTheme;

    ThemeData dark(CustomThemeConfig config) =>
        buildThemePack(CustomThemePack(uuid: 'x', name: 'x', lightConfig: config, darkConfig: config)).darkTheme!;

    test('takes the name, and has no dark theme without a dark config', () {
      final pack = buildThemePack(ocean);

      expect(pack.name, 'Ocean');
      expect(pack.lightTheme.brightness, Brightness.light);
      expect(pack.darkTheme, isNull);
      expect(pack.brandingIcon, isNull);
    });

    test('builds the dark theme from the dark config', () {
      final pack = buildThemePack(lava);

      expect(pack.darkTheme!.brightness, Brightness.dark);
      expect(pack.darkTheme!.scaffoldBackgroundColor.toARGB32(), 0xFF000000, reason: 'true black');
    });

    test('uses the primary color', () {
      expect(light(const CustomThemeConfig(primaryColor: red)).colorScheme.primary.toARGB32(), red);
      expect(dark(const CustomThemeConfig(primaryColor: red)).colorScheme.primary.toARGB32(), red);
    });

    test('follows the Material 3 switch', () {
      expect(light(const CustomThemeConfig(primaryColor: red)).useMaterial3, isTrue);
      expect(light(const CustomThemeConfig(primaryColor: red, useMaterial3: false)).useMaterial3, isFalse);
    });

    test('without Material 3 the picked secondary and tertiary colors are used as they are', () {
      final theme = light(
        const CustomThemeConfig(primaryColor: red, secondaryColor: teal, tertiaryColor: navy, useMaterial3: false),
      );

      expect(theme.colorScheme.secondary.toARGB32(), teal);
      expect(theme.colorScheme.tertiary.toARGB32(), navy);
    });

    test('with Material 3 the color spread decides whether the secondary color is used', () {
      const config = CustomThemeConfig(primaryColor: red, secondaryColor: teal);

      expect(light(config).colorScheme.secondary.toARGB32(), isNot(teal), reason: 'spread 1: primary only');
      expect(light(config.copyWith(usedColors: 2)).colorScheme.secondary.toARGB32(), teal);
    });

    test('applies the surface and app bar color overrides', () {
      final theme = dark(const CustomThemeConfig(primaryColor: red, surfaceColor: navy, appBarColor: teal));

      expect(theme.colorScheme.surface.toARGB32(), navy);
      expect(theme.appBarTheme.backgroundColor!.toARGB32(), teal);
    });

    test('the app bar style sets the app bar color if there is no override', () {
      // Index 1 is "Primary" in the editor
      final theme = light(const CustomThemeConfig(primaryColor: red, appBarStyleIndex: 1));

      expect(theme.appBarTheme.backgroundColor!.toARGB32(), red);
    });

    test('pure white and true black only apply with Material 3', () {
      const white = 0xFFFFFFFF;
      const black = 0xFF000000;
      const blended = CustomThemeConfig(primaryColor: red, blendLevel: 30, lightIsWhite: true, darkIsTrueBlack: true);

      expect(light(blended).scaffoldBackgroundColor.toARGB32(), white);
      expect(light(blended.copyWith(lightIsWhite: false)).scaffoldBackgroundColor.toARGB32(), isNot(white));
      expect(dark(blended).scaffoldBackgroundColor.toARGB32(), black);
      expect(dark(blended.copyWith(useMaterial3: false)).scaffoldBackgroundColor.toARGB32(), isNot(black));
    });

    test('provides the colors the app reads from the theme', () {
      expect(light(const CustomThemeConfig(primaryColor: red)).extension<CustomColors>(), CustomColors.light);
      expect(dark(const CustomThemeConfig(primaryColor: red)).extension<CustomColors>(), CustomColors.dark);
    });

    test('tolerates values the editor would not store', () {
      const config = CustomThemeConfig(
        primaryColor: red,
        surfaceModeIndex: 99,
        appBarStyleIndex: -3,
        blendLevel: 500,
        usedColors: 0,
        fontFamily: 'Definitely Not A Font',
      );

      expect(() => light(config), returnsNormally);
      expect(() => dark(config), returnsNormally);
    });

    test('a logo that does not exist anymore is ignored', () {
      final pack = buildThemePack(ocean.copyWith(logoPath: '/nowhere/logo.png', logoDarkPath: ''));

      expect(pack.brandingIcon, isNull);
      expect(pack.brandingIconDark, isNull);
    });
  });
}
