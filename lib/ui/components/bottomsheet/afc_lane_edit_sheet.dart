/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/data/dto/machine/afc/afc_lane.dart';
import 'package:common/service/ui/bottom_sheet_service_interface.dart';
import 'package:common/ui/components/sheet_search_header.dart';
import 'package:common/ui/components/spool_widget.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mobileraker_pro/spoolman/dto/get_spool.dart';
import 'package:mobileraker_pro/spoolman/ui/select_spoolman_sheet.dart';
import 'package:smooth_sheets/smooth_sheets.dart';

import '../../../service/ui/bottom_sheet_service_impl.dart';
import 'color_picker_sheet.dart';

/// Edits an AFC lane: the color, material and remaining weight of its filament, and its runout lane. It also has the
/// buttons that move the filament of the lane (load, unload and eject) and, with Spoolman, the spool that is in it.
///
/// The sheet only collects what to do. It pops with [BottomSheetResult.confirmed] and one of: an [AfcLaneEdit] holding
/// the changed values, the [AfcLaneAction] that was picked, or the [AfcLaneSpool] that was picked. The caller sends
/// them to the printer.
class AfcLaneEditSheet extends HookConsumerWidget {
  const AfcLaneEditSheet({super.key, required this.args});

  static const materialFieldKey = Key('afcLaneEditMaterial');
  static const weightFieldKey = Key('afcLaneEditWeight');
  static const colorTileKey = Key('afcLaneEditColor');
  static const runoutKey = Key('afcLaneEditRunout');
  static const actionsKey = Key('afcLaneEditActions');
  static const spoolTileKey = Key('afcLaneEditSpool');

  /// Spools heavier than this are treated as a typo
  static const maxWeight = 100000;

  static const _commonMaterials = ['PLA', 'PETG', 'ABS', 'ASA', 'TPU', 'PA', 'PC'];

  // The material is sent as a G-code parameter: no spaces, quotes or comment characters
  static final _materialPattern = RegExp(r'^[A-Za-z0-9+\-_.]+$');

  final AfcLaneEditSheetArgs args;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lane = args.lane;
    final themeData = Theme.of(context);

    final color = useState<String?>(lane.hexColor);
    final materialCtl = useTextEditingController(text: lane.material ?? '');
    final weightCtl = useTextEditingController(text: lane.weight?.round().toString() ?? '');
    final runoutLane = useState<String?>(lane.runoutLane);
    useListenable(materialCtl);
    useListenable(weightCtl);

    // The lane can not be its own runout lane
    final runoutLanes = <String>{...args.runoutLanes, ?lane.runoutLane}..remove(lane.name);

    final material = materialCtl.text.trim();
    final weightText = weightCtl.text.trim();
    final weight = int.tryParse(weightText);

    final materialError = material.isNotEmpty && !_materialPattern.hasMatch(material)
        ? tr('components.afc_lane_edit_sheet.material_invalid')
        : null;
    final weightError = weightText.isNotEmpty && (weight == null || weight > maxWeight)
        ? tr('components.afc_lane_edit_sheet.weight_invalid', args: [maxWeight.toString()])
        : null;

    final edit = AfcLaneEdit(
      color: color.value != lane.hexColor ? color.value : null,
      material: material.isNotEmpty && material != (lane.material ?? '') ? material : null,
      weight: weight != null && weight != lane.weight?.round() ? weight : null,
      runoutChanged: runoutLane.value != lane.runoutLane,
      runoutLane: runoutLane.value,
    );
    final canSave = materialError == null && weightError == null && !edit.isEmpty;

    Future<void> pickColor() async {
      final result = await ref
          .read(bottomSheetServiceProvider)
          .show(
            BottomSheetConfig(
              type: SheetType.colorPicker,
              data: ColorPickerSheetArgs(initialColor: color.value, clearIcon: Icons.format_color_reset),
            ),
          );
      final picked = result.data;
      if (!context.mounted || !result.confirmed || picked is! String) return;
      color.value = picked.replaceFirst('#', '').toUpperCase();
    }

    Future<void> pickSpool() async {
      final result = await ref
          .read(bottomSheetServiceProvider)
          .show(
            BottomSheetConfig(
              type: SheetType.spoolPicker,
              data: PickSpoolSheetArgs(machineUUID: args.spoolmanMachineUUID!, selectedSpoolId: lane.spoolId),
            ),
          );
      final picked = result.data;
      if (!result.confirmed || picked is! GetSpool) return;
      // The router still has the sheet of the spools on top until it rebuilt: popping right away would pop that one
      // a second time
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted) return;
      context.pop(BottomSheetResult.confirmed(AfcLaneSpool(picked.id)));
    }

    Widget action(AfcLaneAction action, IconData icon, String label, bool enabled) => Expanded(
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
        onPressed: enabled ? () => context.pop(BottomSheetResult.confirmed(action)) : null,
        icon: Icon(icon, size: 18),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );

    final body = SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // As in Mainsail: a lane without filament has nothing to move
          if (lane.prep && lane.load) ...[
            Row(
              key: actionsKey,
              children: [
                action(AfcLaneAction.load, Icons.arrow_downward, tr('general.load'), args.canLoad),
                const Gap(8),
                action(AfcLaneAction.unload, Icons.arrow_upward, tr('general.unload'), args.canUnload),
                const Gap(8),
                action(
                  AfcLaneAction.eject,
                  Icons.eject,
                  tr('pages.dashboard.control.afc_card.eject'),
                  args.canEject,
                ),
              ],
            ),
            const Divider(height: 24),
          ],
          if (args.spoolmanMachineUUID != null) ...[
            ListTile(
              key: spoolTileKey,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.album_outlined),
              title: Text(
                lane.spoolId != null
                    ? '${tr('pages.spoolman.spool.one')} #${lane.spoolId}'
                    : tr('pages.dashboard.control.spoolman_card.title'),
              ),
              subtitle: Text(
                args.afcHasSpoolman
                    ? 'components.afc_lane_edit_sheet.spool_hint'
                    : 'components.afc_lane_edit_sheet.spool_unavailable',
              ).tr(),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (lane.spoolId != null)
                    IconButton(
                      tooltip: tr('general.remove'),
                      icon: const Icon(Icons.link_off),
                      // AFC ignores the spool while it does not know Spoolman
                      onPressed: args.afcHasSpoolman
                          ? () => context.pop(BottomSheetResult.confirmed(const AfcLaneSpool(null)))
                          : null,
                    ),
                  TextButton(
                    onPressed: args.afcHasSpoolman ? pickSpool : null,
                    child: const Text('pages.dashboard.control.spoolman_card.select_spool').tr(),
                  ),
                ],
              ),
            ),
            const Divider(height: 24),
          ],
          ListTile(
            key: colorTileKey,
            contentPadding: EdgeInsets.zero,
            leading: SpoolWidget(color: color.value, height: 44),
            title: const Text('components.afc_lane_edit_sheet.color').tr(),
            subtitle: Text(color.value != null ? '#${color.value}' : '-'),
            trailing: const Icon(Icons.chevron_right),
            onTap: pickColor,
          ),
          const Gap(8),
          TextField(
            key: materialFieldKey,
            controller: materialCtl,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: tr('components.afc_lane_edit_sheet.material'),
              errorText: materialError,
            ),
          ),
          const Gap(8),
          Wrap(
            spacing: 8,
            children: [
              for (final common in _commonMaterials)
                ChoiceChip(
                  label: Text(common),
                  selected: material == common,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => materialCtl.text = common,
                ),
            ],
          ),
          const Gap(16),
          TextField(
            key: weightFieldKey,
            controller: weightCtl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: tr('components.afc_lane_edit_sheet.weight'),
              suffixText: 'g',
              errorText: weightError,
            ),
          ),
          if (runoutLanes.isNotEmpty) ...[
            const Gap(16),
            Text(
              tr('components.afc_lane_edit_sheet.runout'),
              style: themeData.textTheme.bodySmall?.copyWith(color: themeData.colorScheme.onSurfaceVariant),
            ),
            const Gap(4),
            Wrap(
              key: runoutKey,
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('general.none').tr(),
                  selected: runoutLane.value == null,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => runoutLane.value = null,
                ),
                for (final candidate in runoutLanes)
                  ChoiceChip(
                    label: Text(candidate),
                    selected: runoutLane.value == candidate,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => runoutLane.value = candidate,
                  ),
              ],
            ),
            const Gap(4),
            Text(
              tr('components.afc_lane_edit_sheet.runout_hint'),
              style: themeData.textTheme.bodySmall?.copyWith(color: themeData.colorScheme.onSurfaceVariant),
            ),
          ],
          const Gap(8),
        ],
      ),
    );

    const buttonSize = Size.fromHeight(48);
    final materialLocalizations = MaterialLocalizations.of(context);

    return SheetContentScaffold(
      topBar: SheetSearchHeader(
        title: tr('components.afc_lane_edit_sheet.title', args: [lane.name]),
        subtitle: lane.map.isEmpty ? null : lane.map.join(', '),
      ),
      body: body,
      bottomBarVisibility: BottomBarVisibility.always(),
      bottomBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: buttonSize),
                  onPressed: () => context.pop(BottomSheetResult.dismissed()),
                  child: Text(materialLocalizations.cancelButtonLabel),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: buttonSize),
                  onPressed: canSave ? () => context.pop(BottomSheetResult.confirmed(edit)) : null,
                  child: Text(materialLocalizations.saveButtonLabel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class AfcLaneEditSheetArgs {
  const AfcLaneEditSheetArgs({
    required this.lane,
    this.runoutLanes = const [],
    this.canLoad = false,
    this.canUnload = false,
    this.canEject = false,
    this.spoolmanMachineUUID,
    this.afcHasSpoolman = false,
  });

  final AfcLane lane;

  /// Names of the lanes that can take over once the [lane] runs out. Without any, the runout lane can not be edited.
  final List<String> runoutLanes;

  /// The filament of the [lane] can be loaded into the toolhead right now
  final bool canLoad;

  /// The filament of the [lane] can be unloaded from the toolhead right now
  final bool canUnload;

  /// The filament can be ejected from the [lane] right now
  final bool canEject;

  /// The machine whose Spoolman has the spools the [lane] can be given, null if its Moonraker has no Spoolman
  final String? spoolmanMachineUUID;

  /// AFC knows that Spoolman. Without that it ignores the spool of a lane, so none can be picked.
  final bool afcHasSpoolman;
}

/// The Spoolman spool picked for a lane in the [AfcLaneEditSheet].
final class AfcLaneSpool {
  const AfcLaneSpool(this.spoolId);

  /// Null to take the spool off the lane
  final int? spoolId;

  @override
  bool operator ==(Object other) => other is AfcLaneSpool && other.spoolId == spoolId;

  @override
  int get hashCode => spoolId.hashCode;

  @override
  String toString() => 'AfcLaneSpool{${spoolId ?? 'none'}}';
}

/// What to do with the filament of a lane, picked in the [AfcLaneEditSheet].
enum AfcLaneAction {
  /// Load it into the toolhead
  load,

  /// Pull it out of the toolhead, it stays in the lane
  unload,

  /// Pull it out of the lane, so that its spool can be removed
  eject,
}

/// The values of a lane that were changed in the [AfcLaneEditSheet]. A value that was not changed is null.
final class AfcLaneEdit {
  const AfcLaneEdit({this.color, this.material, this.weight, this.runoutChanged = false, this.runoutLane});

  /// As `RRGGBB`
  final String? color;
  final String? material;

  /// In gram
  final int? weight;

  /// The runout lane has no "unchanged" value of its own, as null is no runout lane
  final bool runoutChanged;

  /// Only meaningful if [runoutChanged]: the new runout lane, null for none
  final String? runoutLane;

  bool get isEmpty => color == null && material == null && weight == null && !runoutChanged;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AfcLaneEdit &&
          color == other.color &&
          material == other.material &&
          weight == other.weight &&
          runoutChanged == other.runoutChanged &&
          (!runoutChanged || runoutLane == other.runoutLane);

  @override
  int get hashCode => Object.hash(color, material, weight, runoutChanged, runoutChanged ? runoutLane : null);

  @override
  String toString() =>
      'AfcLaneEdit{color: $color, material: $material, weight: $weight, '
      'runout: ${runoutChanged ? (runoutLane ?? 'none') : 'unchanged'}}';
}
