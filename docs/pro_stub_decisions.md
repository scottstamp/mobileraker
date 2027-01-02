# Design decisions: G-code preview and WebRTC webcams

Written on 2027-01-01 while both features were built into the `mobileraker_pro_pub` fork without anyone to ask.
Each decision names what was chosen, why, and what the alternative would have been, so that any of them can be
overruled later. Paths are relative to the `mobileraker_pro_pub` repository unless they start with `test/` (this
repository).

Neither feature has tests in the app that describe the closed-source original, unlike Spoolman. The only fixed
points were the parts of the app that call into the package (`lib/ui/screens/gcode_preview/gcode_preview_page.dart`,
`lib/ui/components/webcam/webcam_webrtc.dart`), the model classes the stub already had, and the translations.

## G-code preview

### What was built

| Part | File |
| --- | --- |
| Moves of a file, stored as flat typed lists | `lib/gcode_preview/data/model/gcode_moves.dart` |
| Parser, fed with the bytes of a file; `parseGCodeFile` runs it in a background isolate | `lib/gcode_preview/gcode_parser.dart` |
| Download and parse with progress | `lib/gcode_preview/providers.dart` |
| Layer to paths | `lib/gcode_preview/gcode_layer_renderer.dart` |
| Widget that paints a layer on the bed | `lib/gcode_preview/ui/gcode_layer_visualizer.dart` |
| Dashboard card | `lib/gcode_preview/ui/gcode_preview_card.dart` |

### Decisions

1. **2D, one layer at a time, seen from above.** The page of the app already has a layer slider, a move slider and
   an `InteractiveViewer` around a single widget, and the stub models are layers and moves. A 3D view would need a
   renderer of its own and a different page.

2. **Layers come from the slicer's comments, with a fallback.** A layer starts at `;LAYER_CHANGE` (PrusaSlicer,
   SuperSlicer, OrcaSlicer), `;LAYER:` (Cura, ideaMaker), `; CHANGE_LAYER` (Bambu Studio) or `; layer ` (Simplify3D).
   A file without any of them is cut where an extrusion starts at least 0.04 mm higher than the current layer. The
   threshold keeps a vase-mode print from becoming one layer per move; a nozzle hop is ignored because nothing is
   extruded up there. Alternative: always go by height, which is what simpler viewers do and which miscounts with
   Z-hop and variable layer height.

3. **What is printed before the slicer's first layer belongs to the first layer.** A purge line would otherwise be
   "layer 1" and every layer number would be off by one against the slicer.

4. **The height of a layer is the height of its first extrusion**, not the height the toolhead came from.

5. **Supported commands:** `G0`/`G1`, `G2`/`G3` with `I`/`J` (drawn as segments of at most 1 mm), `G90`/`G91`,
   `M82`/`M83`, `G92`, `G28`, `G10`/`G11`. `G90`/`G91` do not switch the extruder mode, as in Klipper. Arcs in the
   `R` form are drawn as a straight line: slicers and ArcWelder write `I`/`J`. Macros are not expanded, so moves made
   by `START_PRINT` and the like are not in the preview. There is no way to know them from the file.

6. **Retractions are points, not moves.** A retraction or its undoing is stored as a move of its own type at the
   place it happens, so that the settings can show or hide them.

7. **Moves are flat typed lists** (`Float32List` for X and Y, one byte for the type, `Uint32List` for the position
   in the file) instead of objects. A 50 MB file has more than a million moves. Z is only kept per layer, which is
   all a view from above needs.

8. **File positions are byte offsets of lines.** Moonraker reports the print progress as a byte position
   (`virtual_sdcard.file_position`), so the parser works on bytes and never on decoded text. The live preview is a
   binary search for that position.

9. **Parsing runs in an isolate** and hands the result over without copying (`Isolate.exit`). Measured on the
   desktop with a real 5.6 MB OrcaSlicer file from the printer: 113 ms for 194,527 moves, 39 layers (the slicer says
   39), all layers rendered in 32 ms.

10. **The file is downloaded fresh each time, nothing is cached on disk.** `FileService.downloadFile` would reuse a
    copy younger than an hour, but a file that is sliced again keeps its name. The parsed result is kept in memory
    for 3 minutes after its last listener, so the dashboard card and the page share one download. The downloaded
    copy is deleted after parsing. Consequence: the "Loading cached preview…" text of the page is never shown.
    Alternative: cache the parsed moves on disk keyed by name, size and modification time.

11. **The dashboard card does not download on its own.** It is only shown while something is printed and starts
    with a "Load Preview (size)" button. The dashboard is also opened over mobile data and through remote
    connections, and a G-code file can be tens of megabytes. This needed one new text,
    `pages.dashboard.control.gcode_preview_card.load`. Alternative: load automatically as soon as a print starts.

12. **"Follow Progress" is a switch on the card.** On: the card shows the layer and the moves the printer has
    reached. Off: a slider picks the layer. The existing translation `follow` suggested the feature, its shape is a
    guess.

13. **The card is hidden for kinematics without a rectangular bed** (`delta`, `rotary_delta`, `polar`, `winch`)
    and shows the existing "not supported" text instead. The page of the app has no such check and would draw
    those printers with a wrong origin.

14. **Line width is 0.4 mm times the multiplier of the settings, never thinner than one pixel.** The file does not
    reliably say the nozzle size. Without the minimum, a whole bed on a phone would be almost invisible.

15. **Colors come from the theme:** printed lines in the primary color, travels thin in the tertiary color,
    retractions as red dots and their undoing as green dots, the toolhead as a ring in the error color.

16. **The card is part of the default dashboard layout,** after the webcam. It takes no room unless something is
    printed. A printer with a saved layout does not get it on its own: add it in the dashboard editor.

### Not tested

- A live print. The card and the live mode of the page were only driven by tests with a made-up file position.
- Large files on the phone (memory and parse time). The figures above are from the desktop.
- Files from slicers other than OrcaSlicer, apart from the markers in unit tests.

### Worth a second look

- Decision 11: whether the card should load on its own.
- Decision 10: whether a disk cache is wanted.
- Toolchangers: all tools are drawn in one color. The moves carry no tool number.

## WebRTC webcams

### What was built

| Part | File |
| --- | --- |
| Signalling per streamer, plain Dart | `lib/webrtc/webrtc_signaling.dart` |
| The seam between the widget and the native WebRTC stack | `lib/webrtc/webrtc_backend.dart` |
| The native stack: `flutter_webrtc` 1.8.0 | `lib/webrtc/flutter_webrtc_backend.dart` |
| The webcam widget the app already calls | `lib/webrtc/ui/webrtc.dart` |

Supported: `webrtc-camerastreamer`, `webrtc-mediamtx`, `webrtc-go2rtc`. The protocol of each was taken from the
source of Mainsail (`src/components/webcams/streamers/`), not from memory.

### Decisions

1. **`flutter_webrtc` as the WebRTC stack.** It is the maintained Flutter binding of libwebrtc and the only
   realistic choice. Cost: the debug APK is now about 305 MB (it holds the native libraries for all ABIs). How much
   a release build grows was not measured; libwebrtc is usually around 10 MB per ABI. It needs no extra Android
   permission for receiving only.

2. **All signalling is HTTP through the `Dio` of the machine.** The app hands the widget that `Dio`, which already
   carries the API key and the settings for remote connections. So no WebSocket is opened, also not for go2rtc.

3. **go2rtc over its HTTP endpoint instead of its WebSocket.** Mainsail uses `api/ws`. go2rtc also answers a WHEP
   style `POST api/webrtc?src=...`, which is the same code path as MediaMTX here. The stream URL may be any of
   go2rtc's pages or API addresses: the endpoint is derived from it and only `src` is kept. Risk: this was not run
   against a real go2rtc. If it turns out not to work, the WebSocket variant is the fallback.

4. **No trickle ICE.** The phone waits up to 2 seconds for its own candidates and sends them inside the offer or
   answer. That removes the candidate exchange, which differs per streamer (`PATCH` with an SDP fragment for
   WHEP, extra posts for camera-streamer). Cost: a stream starts up to 2 seconds later on networks where gathering
   does not finish on its own.

5. **No STUN server of a third party.** Mainsail asks Google's STUN server by default for go2rtc and optionally for
   camera-streamer. Here only the ICE servers the streamer itself names are used (camera-streamer sends them with
   its offer). On the local network and through a VPN this makes no difference. Consequence: a stream through
   NAT without a VPN will not connect. To change it, pass servers in `WhepSignaling.negotiate` and in the request
   of `CameraStreamerSignaling`. This is the decision most worth revisiting if the camera is watched remotely.

6. **camera-streamer keep-alive is answered.** The request says `keepAlive: true`, and the phone answers the
   streamer's `ping` on the data channel with `pong`, as Mainsail does. Otherwise the streamer ends the stream.

7. **Video only.** No audio track is asked for. A printer camera has nothing worth hearing, and audio would need
   audio routing on the phone.

8. **The WHEP session is ended on close** with a `DELETE` to the address the streamer returned, so MediaMTX frees
   it right away instead of after its timeout.

9. **Creality's WebRTC (`webrtc-creality`) is not implemented.** Neither Mainsail nor Fluidd has it, so there
   was no reference to check a protocol against. The widget shows "not supported" for it instead of guessing.

10. **Errors use the app's existing webcam status views,** with a retry. A stream counts as failed if signalling
    fails, if no frame arrives within 20 seconds, or if the connection is lost. There is no automatic reconnect:
    a stream that fails once usually fails again, and the retry button is one tap.

11. **A backend interface sits between the widget and the plugin** (`WebRtcBackend`, `WebRtcVideo`, `WebRtcPeer`).
    The plugin can not run in widget tests, so everything except the thin plugin wrapper is tested against fakes.

### Not tested

- **Any real stream.** The printer's camera is MJPEG. Signalling is tested against fake streamers that follow
  Mainsail's protocol, the widget against a fake video. `flutter_webrtc_backend.dart` has no test at all: it
  compiles and the plugin registers in the app, nothing more is known.
- iOS.
- Remote connections (OctoEverywhere, the manual remote interface).

### Worth a second look

- Decision 5 (no STUN) and decision 3 (go2rtc over HTTP), as soon as a WebRTC camera exists to try them on.
- Whether the APK size is acceptable, or WebRTC should be left out of builds that do not need it.

## Verification, both features

- `flutter test` in this repository: 1099 passed, 3 failed. The 3 are the IPv6 tests in
  `test/unit/util/custom_form_builder_validators_test.dart`, which fail without these changes as well.
- New tests: `test/unit/gcode_preview/`, `test/widget/ui/components/gcode_preview/`, `test/unit/webrtc/`,
  `test/widget/ui/components/webcam/webrtc_test.dart`.
- `flutter analyze`: no errors in either repository.
- Debug APK built and run in the emulator against the real printer: the preview page showed layer 1 of 39 of a real
  file, the MJPEG webcam still played.
