/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'package:common/data/dto/machine/afc/afc.dart';
import 'package:common/data/dto/machine/afc/afc_lane.dart';
import 'package:common/data/dto/machine/print_state_enum.dart';
import 'package:common/service/moonraker/klippy_service.dart';
import 'package:common/service/moonraker/printer_service.dart';
import 'package:common/service/setting_service.dart';
import 'package:common/service/ui/bottom_sheet_service_interface.dart';
import 'package:common/ui/components/async_button_.dart';
import 'package:common/ui/components/async_guard.dart';
import 'package:common/ui/components/skeletons/card_title_skeleton.dart';
import 'package:common/ui/components/skeletons/skeleton_box.dart';
import 'package:common/ui/components/spool_widget.dart';
import 'package:common/util/extensions/async_ext.dart';
import 'package:common/util/extensions/ref_extension.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shimmer/shimmer.dart';

import '../../../../service/ui/bottom_sheet_service_impl.dart';
import '../../../components/bottomsheet/afc_lane_edit_sheet.dart';

part 'afc_card.freezed.dart';
part 'afc_card.g.dart';

/// Shows the lanes of the Armored Turtle AFC add-on (https://www.afcproject.dev) with the filament that is in them.
/// Tapping a lane edits its filament (color, material and remaining weight) and its runout lane.
/// The buttons of a lane load its filament into the toolhead, unload it from there or eject it from the lane.
class AfcCard extends HookConsumerWidget {
  const AfcCard({super.key, required this.machineUUID});

  static Widget preview() {
    return const _Preview();
  }

  final String machineUUID;

  CompositeKey get _hadAfc => CompositeKey.keyWithString(UiKeys.hadAfc, machineUUID);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useAutomaticKeepAlive();
    final hadAfc = ref.read(boolSettingProvider(_hadAfc));

    return AsyncGuard(
      animate: true,
      debugLabel: 'AfcCard-$machineUUID',
      toGuard: _afcCardControllerProvider(machineUUID).selectAs((data) => data.showCard),
      childOnLoading: hadAfc ? const _AfcCardLoading() : null,
      childOnData: Card(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _CardBody(machineUUID: machineUUID),
        ),
      ),
    );
  }
}

class _Preview extends HookWidget {
  static const String _machineUUID = 'preview';

  const _Preview();

  @override
  Widget build(BuildContext context) {
    useAutomaticKeepAlive();
    return ProviderScope(
      overrides: [_afcCardControllerProvider(_machineUUID).overrideWith(_AfcCardPreviewController.new)],
      child: const AfcCard(machineUUID: _machineUUID),
    );
  }
}

class _AfcCardLoading extends StatelessWidget {
  const _AfcCardLoading();

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    return Card(
      child: Shimmer.fromColors(
        baseColor: Colors.grey,
        highlightColor: themeData.colorScheme.surface,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CardTitleSkeleton(),
            for (var i = 0; i < 3; i++)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    SkeletonBox(width: 20, height: 44),
                    Gap(12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [SkeletonBox(width: 120, height: 14), Gap(6), SkeletonBox(width: 80)],
                    ),
                  ],
                ),
              ),
            const Gap(8),
          ],
        ),
      ),
    );
  }
}

class _CardBody extends ConsumerWidget {
  const _CardBody({required this.machineUUID});

  final String machineUUID;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = _afcCardControllerProvider(machineUUID);
    final controller = ref.watch(provider.notifier);
    final model = ref.watch(provider.requireValue());

    final themeData = Theme.of(context);
    final afc = model.afc;
    final units = model.lanesByUnit;

    final Widget? subtitle;
    if (afc?.hasMessage == true) {
      subtitle = Text(
        afc!.message!,
        style: afc.errorState ? TextStyle(color: themeData.colorScheme.error) : null,
      );
    } else if (afc?.currentState?.isNotEmpty == true) {
      subtitle = Text(afc!.currentState!);
    } else {
      subtitle = null;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.hub_outlined),
          title: const Text('pages.dashboard.control.afc_card.title').tr(),
          subtitle: subtitle,
        ),
        for (final (unit, lanes) in units) ...[
          // A single unit needs no header, its lanes are all there is
          if (units.length > 1 && unit != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                unit,
                style: themeData.textTheme.labelLarge?.copyWith(color: themeData.colorScheme.onSurfaceVariant),
              ),
            ),
          for (final lane in lanes)
            _LaneTile(
              lane: lane,
              loaded: model.isLoaded(lane),
              onTap: model.klippyCanReceiveCommands ? () => controller.onEditLane(lane) : null,
              onLoad: model.canLoad(lane) ? () => controller.onLoadLane(lane) : null,
              onUnload: model.canUnload(lane) ? () => controller.onUnloadLane(lane) : null,
              onEject: model.canEject(lane) ? () => controller.onEjectLane(lane) : null,
            ),
        ],
      ],
    );
  }
}

class _LaneTile extends StatelessWidget {
  const _LaneTile({
    required this.lane,
    required this.loaded,
    required this.onTap,
    required this.onLoad,
    required this.onUnload,
    required this.onEject,
  });

  final AfcLane lane;

  /// The lane's filament is in the toolhead
  final bool loaded;

  /// Null if the lane can not be edited right now
  final VoidCallback? onTap;

  /// Null if the filament can not be loaded into the toolhead right now
  final Future<void> Function()? onLoad;

  /// Null if the filament can not be unloaded from the toolhead right now
  final Future<void> Function()? onUnload;

  /// Null if the filament can not be ejected from the lane right now
  final Future<void> Function()? onEject;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final colorScheme = themeData.colorScheme;

    final details = [
      if (lane.isEmpty)
        tr('pages.dashboard.control.afc_card.lane_empty')
      else ...[
        if (lane.material?.isNotEmpty == true) lane.material!,
        if (lane.weight != null) '${lane.weight!.round()} g',
      ],
      if (lane.runoutLane?.isNotEmpty == true)
        tr('pages.dashboard.control.afc_card.runout', args: [lane.runoutLane!]),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Opacity(
                  opacity: lane.isEmpty ? 0.35 : 1,
                  child: SpoolWidget(color: lane.hexColor, height: 44),
                ),
                const Gap(12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              lane.name,
                              style: themeData.textTheme.titleMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          for (final tool in lane.map) ...[const Gap(6), _Badge(label: tool)],
                        ],
                      ),
                      if (details.isNotEmpty)
                        Text(
                          details.join(' · '),
                          style: themeData.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                if (loaded) ...[
                  const Gap(8),
                  _Badge(label: tr('pages.dashboard.control.afc_card.lane_loaded'), highlighted: true),
                ],
                if (onTap != null) ...[
                  const Gap(8),
                  Icon(Icons.edit_outlined, size: 18, color: colorScheme.onSurfaceVariant),
                ],
              ],
            ),
          ),
        ),
        // As in Mainsail: a lane without filament has nothing to move
        if (lane.prep && lane.load)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: _LaneAction(icon: Icons.arrow_downward, label: tr('general.load'), onPressed: onLoad),
                ),
                const Gap(8),
                Expanded(
                  child: _LaneAction(icon: Icons.arrow_upward, label: tr('general.unload'), onPressed: onUnload),
                ),
                const Gap(8),
                Expanded(
                  child: _LaneAction(
                    icon: Icons.eject,
                    label: tr('pages.dashboard.control.afc_card.eject'),
                    onPressed: onEject,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _LaneAction extends StatelessWidget {
  const _LaneAction({required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;

  /// Null if the action is not possible right now
  final Future<void> Function()? onPressed;

  @override
  Widget build(BuildContext context) {
    return AsyncOutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      icon: Icon(icon, size: 18),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      onPressed: onPressed,
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, this.highlighted = false});

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final colorScheme = themeData.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: highlighted ? colorScheme.primaryContainer : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label,
          style: themeData.textTheme.labelSmall?.copyWith(
            color: highlighted ? colorScheme.onPrimaryContainer : colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

@riverpod
class _AfcCardController extends _$AfcCardController {
  SettingService get _settingService => ref.read(settingServiceProvider);

  CompositeKey get _hadAfc => CompositeKey.keyWithString(UiKeys.hadAfc, machineUUID);

  bool? _wroteValue;

  @override
  FutureOr<_Model> build(String machineUUID) {
    ref.keepAliveFor();

    final klippyCanReceiveAsync = ref.watch(
      klipperProvider(machineUUID).selectAs((data) => data.klippyCanReceiveCommands),
    );
    final isPrintingAsync = ref.watch(
      printerProvider(machineUUID).selectAs((data) => data.print.state == PrintState.printing),
    );
    final afcAsync = ref.watch(printerProvider(machineUUID).selectAs((data) => data.afc));
    final lanesAsync = ref.watch(printerProvider(machineUUID).selectAs((data) => data.afcLanes));

    final klippyCanReceiveCommands = klippyCanReceiveAsync.requireValue;
    final isPrinting = isPrintingAsync.requireValue;
    final afc = afcAsync.requireValue;
    final lanesByName = lanesAsync.requireValue;

    // The order of AFC, followed by lanes AFC did not list (should not happen)
    final lanes = [
      for (final name in afc?.lanes ?? const <String>[]) ?lanesByName[name],
      for (final lane in lanesByName.values)
        if (afc?.lanes.contains(lane.name) != true) lane,
    ];

    final model = _Model(
      klippyCanReceiveCommands: klippyCanReceiveCommands,
      isPrinting: isPrinting,
      afc: afc,
      lanes: lanes,
    );

    if (_wroteValue != model.showCard) {
      _wroteValue = model.showCard;
      _settingService.writeBool(_hadAfc, model.showCard);
    }

    return model;
  }

  /// Opens the edit sheet for the [lane] and sends what was changed in it to the printer.
  Future<void> onEditLane(AfcLane lane) async {
    final runoutLanes = [
      for (final other in state.value?.lanes ?? const <AfcLane>[])
        if (other.name != lane.name) other.name,
    ];
    final result = await ref
        .read(bottomSheetServiceProvider)
        .show(
          BottomSheetConfig(
            type: SheetType.afcLaneEdit,
            data: AfcLaneEditSheetArgs(lane: lane, runoutLanes: runoutLanes),
          ),
        );

    final edit = result.data;
    // The card can be gone by the time the sheet is closed
    if (!ref.mounted || !result.confirmed || edit is! AfcLaneEdit) return;

    await ref
        .read(printerServiceProvider(machineUUID))
        .afcSetLaneFilament(lane.name, hexColor: edit.color, material: edit.material, weight: edit.weight);

    if (!ref.mounted || !edit.runoutChanged) return;
    await ref.read(printerServiceProvider(machineUUID)).afcSetLaneRunout(lane.name, edit.runoutLane);
  }

  /// Loads the filament of the [lane] into the toolhead.
  Future<void> onLoadLane(AfcLane lane) => ref.read(printerServiceProvider(machineUUID)).afcLoadLane(lane.name);

  /// Pulls the filament of the [lane] out of the toolhead, it stays in the lane.
  Future<void> onUnloadLane(AfcLane lane) => ref.read(printerServiceProvider(machineUUID)).afcUnloadLane(lane.name);

  /// Pulls the filament out of the [lane], so that its spool can be removed.
  Future<void> onEjectLane(AfcLane lane) => ref.read(printerServiceProvider(machineUUID)).afcEjectLane(lane.name);
}

class _AfcCardPreviewController extends _AfcCardController {
  @override
  Future<_Model> build(String machineUUID) {
    const model = _Model(
      klippyCanReceiveCommands: true,
      afc: Afc(currentLoad: 'lane1', currentState: 'Idle', lanes: ['lane1', 'lane2', 'lane3', 'lane4']),
      lanes: [
        AfcLane(
          name: 'lane1',
          color: '#000000',
          material: 'PETG',
          weight: 742,
          map: ['T0'],
          prep: true,
          load: true,
          toolLoaded: true,
        ),
        AfcLane(name: 'lane2', color: '#F5F5F5', material: 'PLA', weight: 920, map: ['T1'], prep: true, load: true),
        AfcLane(name: 'lane3', color: '#FF8B00', material: 'PLA', weight: 807, map: ['T2'], prep: true, load: true),
        AfcLane(name: 'lane4', map: ['T3']),
      ],
    );
    state = const AsyncValue.data(model);
    return Future.value(model);
  }

  @override
  Future<void> onEditLane(AfcLane lane) async {
    // do nothing in preview
  }

  @override
  Future<void> onLoadLane(AfcLane lane) async {
    // do nothing in preview
  }

  @override
  Future<void> onUnloadLane(AfcLane lane) async {
    // do nothing in preview
  }

  @override
  Future<void> onEjectLane(AfcLane lane) async {
    // do nothing in preview
  }
}

@freezed
sealed class _Model with _$Model {
  const _Model._();

  const factory _Model({
    required bool klippyCanReceiveCommands,

    /// A print is running, a paused print does not count
    @Default(false) bool isPrinting,
    required Afc? afc,
    @Default([]) List<AfcLane> lanes,
  }) = __Model;

  bool get showCard => afc != null && lanes.isNotEmpty;

  /// The filament of the [lane] is in the toolhead
  bool isLoaded(AfcLane lane) => lane.toolLoaded || afc?.currentLoad == lane.name;

  // The rules of Mainsail: the toolhead is not touched during a print, a lane in the toolhead can not be ejected.
  // On top of them a lane is only loaded into a free toolhead, AFC would swap the filament otherwise.

  bool canLoad(AfcLane lane) =>
      klippyCanReceiveCommands &&
      !isPrinting &&
      !lanes.any((other) => other.extruder == lane.extruder && isLoaded(other));

  bool canUnload(AfcLane lane) => klippyCanReceiveCommands && !isPrinting && isLoaded(lane);

  bool canEject(AfcLane lane) => klippyCanReceiveCommands && !isLoaded(lane);

  /// The [lanes] grouped by their unit, keeping the order of the lanes.
  List<(String?, List<AfcLane>)> get lanesByUnit {
    final units = <(String?, List<AfcLane>)>[];
    for (final lane in lanes) {
      if (units.isEmpty || units.last.$1 != lane.unit) {
        units.add((lane.unit, [lane]));
      } else {
        units.last.$2.add(lane);
      }
    }
    return units;
  }
}
