/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:common/data/enums/webcam_service_type.dart';
import 'package:common/ui/components/webcam_status_view.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/webrtc/ui/webrtc.dart';
import 'package:mobileraker_pro/webrtc/webrtc_backend.dart';
import 'package:mobileraker_pro/webrtc/webrtc_signaling.dart';
import 'package:test_support/test_support.dart';

// Covers the WebRTC webcam widget of the mobileraker_pro package this app is built with. The native WebRTC stack
// is replaced by a fake: what is tested is what the widget shows while a stream starts, plays and fails.
void main() {
  setUpWidgetTests();

  late _Backend backend;
  late _Streamer streamer;

  Future<void> pumpCam(
    WidgetTester tester, {
    WebcamServiceType service = WebcamServiceType.webRtcMediaMtx,
    int rotation = 0,
  }) async {
    await tester.pumpApp(
      Center(
        child: WebRtc(
          camUri: Uri.parse('http://cam:8889/printer'),
          dio: Dio()..httpClientAdapter = streamer,
          service: service,
          rotation: rotation,
          stackContent: const [Text('FPS')],
          imageBuilder: (_, image) => KeyedSubtree(key: const Key('built'), child: image),
        ),
      ),
      overrides: [webRtcBackendProvider.overrideWithValue(backend), ...uiServiceOverrides()],
    );
    // The status views animate without an end
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> firstFrame(WidgetTester tester, [Size size = const Size(1280, 960)]) async {
    backend.videos.last.size.value = size;
    await tester.pump();
  }

  setUp(() {
    backend = _Backend();
    streamer = _Streamer();
  });

  testWidgets('shows that it connects until the first frame is there', (tester) async {
    await pumpCam(tester);

    expect(find.byType(WebcamLoadingView), findsOneWidget);
    expect(find.text('FPS'), findsNothing);
    expect(find.text('video'), findsOneWidget, reason: 'the video is built already, to receive its first frame');
    expect(streamer.requests, ['POST http://cam:8889/printer/whep']);
    expect(backend.videos.single.peer?.answer, 'v=0 answer');
    await tester.unmountApp();
  });

  testWidgets('plays the video in its own shape, with what is drawn over it', (tester) async {
    await pumpCam(tester);

    await firstFrame(tester);

    expect(find.byType(WebcamLoadingView), findsNothing);
    expect(find.text('FPS'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('built')), matching: find.text('video')), findsOneWidget);
    final size = tester.getSize(find.byType(AspectRatio));
    expect(size.width / size.height, closeTo(4 / 3, 0.01));
    await tester.unmountApp();
  });

  testWidgets('turns the video the way the webcam is set up', (tester) async {
    await pumpCam(tester, rotation: 270);
    await firstFrame(tester);

    expect(tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns, 3);
    await tester.unmountApp();
  });

  testWidgets('shows why the stream could not be started, and starts it again on retry', (tester) async {
    streamer.status = 404;
    await pumpCam(tester);

    expect(find.byType(WebcamErrorView), findsOneWidget);
    expect('${tester.widget<WebcamErrorView>(find.byType(WebcamErrorView)).error}', contains('404'));
    expect(backend.videos.single.disposed, isTrue);

    streamer.status = 201;
    tester.widget<WebcamErrorView>(find.byType(WebcamErrorView)).onRetry!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await firstFrame(tester);

    expect(find.byType(WebcamErrorView), findsNothing);
    expect(find.text('FPS'), findsOneWidget);
    expect(backend.videos, hasLength(2));
    await tester.unmountApp();
  });

  testWidgets('a stream that never sends video is an error', (tester) async {
    await pumpCam(tester);

    await tester.pump(WebRtc.startTimeout);

    expect(find.byType(WebcamErrorView), findsOneWidget);
    expect(backend.videos.single.disposed, isTrue);
    await tester.unmountApp();
  });

  testWidgets('a video that plays is not timed out', (tester) async {
    await pumpCam(tester);
    await firstFrame(tester);

    await tester.pump(WebRtc.startTimeout * 2);

    expect(find.byType(WebcamErrorView), findsNothing);
    await tester.unmountApp();
  });

  testWidgets('a lost connection is an error', (tester) async {
    await pumpCam(tester);
    await firstFrame(tester);

    backend.videos.single.lostCompleter.complete('The connection to the webcam was lost');
    await tester.pump();
    await tester.pump();

    expect(find.byType(WebcamErrorView), findsOneWidget);
    expect(find.text('FPS'), findsNothing);
    await tester.unmountApp();
  });

  testWidgets('a streamer whose signalling is not known is an error, nothing is opened', (tester) async {
    await pumpCam(tester, service: WebcamServiceType.webRtcCreality);

    expect(find.byType(WebcamErrorView), findsOneWidget);
    expect('${tester.widget<WebcamErrorView>(find.byType(WebcamErrorView)).error}', contains('not supported'));
    expect(backend.videos, isEmpty);
    expect(streamer.requests, isEmpty);
    await tester.unmountApp();
  });

  testWidgets('closes the stream when the widget is gone', (tester) async {
    await pumpCam(tester);
    await firstFrame(tester);

    await tester.unmountApp();
    await tester.pump();

    expect(backend.videos.single.disposed, isTrue);
    expect(streamer.requests.last, 'DELETE http://cam:8889/printer/whep/session-1');
  });
}

class _Backend implements WebRtcBackend {
  final List<_Video> videos = [];

  @override
  Future<WebRtcVideo> openVideo() async {
    final video = _Video();
    videos.add(video);
    return video;
  }
}

class _Video implements WebRtcVideo {
  final ValueNotifier<Size?> size = ValueNotifier(null);
  final Completer<Object> lostCompleter = Completer();
  _Peer? peer;
  bool disposed = false;

  @override
  ValueListenable<Size?> get videoSize => size;

  @override
  Future<Object> get lost => lostCompleter.future;

  @override
  Future<WebRtcPeer> createPeer(List<IceServer> iceServers) async => peer = _Peer();

  @override
  Widget buildView(BuildContext context) => const ColoredBox(color: Colors.black, child: Text('video'));

  @override
  Future<void> dispose() async => disposed = true;
}

class _Peer implements WebRtcPeer {
  String? answer;

  @override
  Future<String> createOffer() async => 'v=0 offer';

  @override
  Future<String> acceptOffer(String offer) async => 'v=0 answer';

  @override
  Future<void> setAnswer(String answer) async => this.answer = answer;
}

/// A MediaMTX that answers every offer with [status].
class _Streamer implements HttpClientAdapter {
  final List<String> requests = [];
  int status = 201;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add('${options.method} ${options.uri}');
    return ResponseBody.fromString(
      status == 201 ? 'v=0 answer' : 'stream not found',
      status,
      headers: {
        if (status == 201) 'location': ['/printer/whep/session-1'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
