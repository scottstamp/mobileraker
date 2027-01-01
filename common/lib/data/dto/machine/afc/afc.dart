/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:freezed_annotation/freezed_annotation.dart';

part 'afc.freezed.dart';
part 'afc.g.dart';

// "AFC": {
//   "current_load": "lane1",
//   "current_state": "Idle",
//   "error_state": false,
//   "lanes": ["lane1", "lane2", "lane3", "lane4"],
//   "message": {"message": "", "type": ""},
//   ...
// }

/// State of the Armored Turtle AFC (Automated Filament Changer) Klipper add-on, https://www.afcproject.dev
///
/// The lanes themselves are separate objects, see `AfcLane`.
@freezed
sealed class Afc with _$Afc {
  const Afc._();

  @JsonSerializable(fieldRename: FieldRename.snake)
  const factory Afc({
    /// Name of the lane that is loaded into the toolhead
    String? currentLoad,

    /// What AFC is doing, as reported by AFC. E.g. `Idle`
    String? currentState,
    @Default(false) bool errorState,

    /// Names of all lanes, in the order of AFC
    @Default([]) List<String> lanes,
    @JsonKey(readValue: _readMessage) String? message,
  }) = _Afc;

  factory Afc.fromJson(Map<String, dynamic> json) => _$AfcFromJson(json);

  factory Afc.partialUpdate(Afc? current, Map<String, dynamic> partialJson) {
    if (current == null) return Afc.fromJson(partialJson);

    var mergedJson = {...current.toJson(), ...partialJson};
    return Afc.fromJson(mergedJson);
  }

  bool get hasMessage => message?.isNotEmpty == true;
}

/// AFC reports `{"message": "...", "type": "..."}`, our own toJson only the text.
Object? _readMessage(Map json, String key) {
  final raw = json[key];
  if (raw is Map) return raw['message'];
  return raw;
}
