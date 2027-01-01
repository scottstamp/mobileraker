/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:freezed_annotation/freezed_annotation.dart';

part 'afc_lane.freezed.dart';
part 'afc_lane.g.dart';

// "AFC_lane lane1": {
//   "name": "lane1",
//   "unit": "Turtle_1",
//   "extruder": "extruder",
//   "color": "#FF8B00",
//   "material": "PLA",
//   "weight": 806.72,
//   "spool_id": null,
//   "map": ["T2"],
//   "runout_lane": null,
//   "prep": true,
//   "load": true,
//   "tool_loaded": false,
//   ...
// }

/// A lane (filament slot) of the Armored Turtle AFC Klipper add-on, https://www.afcproject.dev
@freezed
sealed class AfcLane with _$AfcLane {
  const AfcLane._();

  @JsonSerializable(fieldRename: FieldRename.snake)
  const factory AfcLane({
    required String name,

    /// Name of the unit (e.g. a Box Turtle) the lane is part of
    String? unit,

    /// Name of the extruder (toolhead) the lane feeds
    String? extruder,

    /// Color as reported by AFC, e.g. `#FF8B00`. Use [hexColor] for a normalized value.
    String? color,
    String? material,

    /// Remaining filament in gram
    @JsonKey(fromJson: _weightFromJson) double? weight,

    /// ID of the Spoolman spool in the lane, null if none was assigned
    @JsonKey(fromJson: _spoolIdFromJson) int? spoolId,

    /// The tools (`T0`, ...) mapped to the lane
    @JsonKey(fromJson: _mapFromJson) @Default([]) List<String> map,

    /// Lane AFC switches to once this one runs out, null if there is none
    @JsonKey(fromJson: _runoutLaneFromJson) String? runoutLane,

    /// Filament is detected at the lane's entry
    @Default(false) bool prep,

    /// Filament is loaded into the lane
    @Default(false) bool load,

    /// The lane's filament is loaded into the toolhead
    @Default(false) bool toolLoaded,
  }) = _AfcLane;

  factory AfcLane.fromJson(Map<String, dynamic> json, [String? name]) =>
      _$AfcLaneFromJson(name != null ? {...json, 'name': name} : json);

  factory AfcLane.partialUpdate(AfcLane current, Map<String, dynamic> partialJson) {
    var mergedJson = {...current.toJson(), ...partialJson};
    return AfcLane.fromJson(mergedJson, current.name);
  }

  /// The [color] as `RRGGBB` (upper case, no `#`), null if the lane has no (valid) color.
  String? get hexColor {
    final raw = color?.trim().replaceFirst('#', '').toUpperCase();
    if (raw == null || !_hexColorPattern.hasMatch(raw)) return null;
    return raw;
  }

  /// No filament in the lane
  bool get isEmpty => !prep && !load;
}

final _hexColorPattern = RegExp(r'^[0-9A-F]{6}$');

// Defensive: older AFC versions reported some values as strings
double? _weightFromJson(Object? raw) => switch (raw) {
  num() => raw.toDouble(),
  String() => double.tryParse(raw),
  _ => null,
};

// AFC reports null for no spool. Defensive: an empty ID is what SET_SPOOL_ID takes for no spool
int? _spoolIdFromJson(Object? raw) => switch (raw) {
  num() => raw.toInt(),
  String() => int.tryParse(raw),
  _ => null,
};

// AFC reports null for no runout lane. Defensive: NONE is what SET_RUNOUT takes for no lane
String? _runoutLaneFromJson(Object? raw) => switch (raw) {
  String() when raw.isNotEmpty && raw.toUpperCase() != 'NONE' => raw,
  _ => null,
};

// AFC reports a list of tools, before it supported multiple mappings a single tool
List<String> _mapFromJson(Object? raw) => switch (raw) {
  List() => [for (final e in raw) e.toString()],
  String() when raw.isNotEmpty => [raw],
  _ => const [],
};
