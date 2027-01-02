/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:convert';
import 'dart:typed_data';

import 'package:common/data/enums/webcam_service_type.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/webrtc/webrtc_signaling.dart';

// Covers how the mobileraker_pro package this app is built with agrees with webcam streamers on a WebRTC stream.
void main() {
  const offerSdp = 'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=phone offer\r\n';
  const answerSdp = 'v=0\r\no=- 3 4 IN IP4 127.0.0.1\r\ns=answer\r\n';

  late _Streamer streamer;
  late Dio dio;
  late _Peer peer;
  late List<List<IceServer>> iceServers;

  Future<WebRtcPeer> createPeer(List<IceServer> servers) async {
    iceServers.add(servers);
    return peer;
  }

  setUp(() {
    streamer = _Streamer();
    dio = Dio(BaseOptions(baseUrl: 'http://printer.local', headers: {'X-Api-Key': 'machine-key'}))
      ..httpClientAdapter = streamer;
    peer = _Peer(offerSdp);
    iceServers = [];
  });

  group('endpoints', () {
    test('MediaMTX serves WHEP below the stream', () {
      expect('${mediaMtxWhepUri(Uri.parse('http://cam:8889/printer'))}', 'http://cam:8889/printer/whep');
      expect('${mediaMtxWhepUri(Uri.parse('http://cam:8889/printer/'))}', 'http://cam:8889/printer/whep');
      expect('${mediaMtxWhepUri(Uri.parse('http://cam:8889/printer/whep'))}', 'http://cam:8889/printer/whep');
    });

    test('go2rtc serves WebRTC at api/webrtc next to its pages, for the same source', () {
      for (final configured in [
        'http://cam:1984/stream.html?src=printer',
        'http://cam:1984/webrtc.html?src=printer&media=video',
        'http://cam:1984/api/ws?src=printer',
        'http://cam:1984/api/webrtc?src=printer',
      ]) {
        expect('${go2RtcWebRtcUri(Uri.parse(configured))}', 'http://cam:1984/api/webrtc?src=printer', reason: configured);
      }
      expect(
        '${go2RtcWebRtcUri(Uri.parse('https://printer.local/go2rtc/stream.html?src=cam+1'))}',
        'https://printer.local/go2rtc/api/webrtc?src=cam+1',
      );
    });

    test('every supported streamer has its signalling, others are turned down', () {
      WebRtcSignaling of(WebcamServiceType service) =>
          WebRtcSignaling.forService(service, camUri: Uri.parse('http://cam/stream?src=a'), dio: dio);

      expect(of(WebcamServiceType.webRtcCamStreamer), isA<CameraStreamerSignaling>());
      expect((of(WebcamServiceType.webRtcMediaMtx) as WhepSignaling).uri.path, '/stream/whep');
      expect((of(WebcamServiceType.webRtcGo2Rtc) as WhepSignaling).uri.path, '/api/webrtc');
      for (final service in [WebcamServiceType.webRtcCreality, WebcamServiceType.mjpegStreamer]) {
        expect(() => of(service), throwsA(isA<WebRtcSignalingException>()), reason: service.name);
      }
    });
  });

  group('WHEP', () {
    final uri = Uri.parse('http://cam:8889/printer/whep');

    test('posts the offer as SDP and takes the answer', () async {
      streamer.answer = (_) => _Answer(201, answerSdp, {'location': '/printer/whep/session-1'});
      final signaling = WhepSignaling(uri: uri, dio: dio, headers: {'Authorization': 'Bearer cam'});

      await signaling.negotiate(createPeer);

      final request = streamer.requests.single;
      expect((request.method, '${request.uri}'), ('POST', 'http://cam:8889/printer/whep'));
      expect(request.headers['content-type'], 'application/sdp');
      expect(request.headers['Authorization'], 'Bearer cam');
      expect(request.headers['X-Api-Key'], 'machine-key', reason: 'sent like any request to the machine');
      expect(request.body, offerSdp);
      expect(peer.answer, answerSdp);
      expect(iceServers, [isEmpty], reason: 'no server of a third party is asked');
    });

    test('ends the session at the streamer when it is closed', () async {
      streamer.answer = (request) =>
          request.method == 'POST' ? _Answer(201, answerSdp, {'location': 'whep/session-1'}) : _Answer(200, '');
      final signaling = WhepSignaling(uri: uri, dio: dio);
      await signaling.negotiate(createPeer);

      await signaling.close();
      await signaling.close();

      expect(streamer.requests.map((r) => '${r.method} ${r.uri}'), [
        'POST http://cam:8889/printer/whep',
        'DELETE http://cam:8889/printer/whep/session-1',
      ]);
    });

    test('a streamer without a session address is not asked to end it', () async {
      streamer.answer = (_) => _Answer(200, answerSdp);
      final signaling = WhepSignaling(uri: uri, dio: dio);
      await signaling.negotiate(createPeer);

      await signaling.close();

      expect(streamer.requests, hasLength(1));
    });

    test('says what the streamer said if it turns the stream down', () async {
      streamer.answer = (_) => _Answer(404, 'stream not found');

      await expectLater(
        WhepSignaling(uri: uri, dio: dio).negotiate(createPeer),
        throwsA(
          isA<WebRtcSignalingException>().having((e) => e.message, 'message', allOf(contains('404'), contains('stream not found'))),
        ),
      );
      expect(peer.answer, isNull);
    });

    test('an answer that is no SDP is an error', () async {
      streamer.answer = (_) => _Answer(200, '<html>login</html>');

      await expectLater(WhepSignaling(uri: uri, dio: dio).negotiate(createPeer), throwsA(isA<WebRtcSignalingException>()));
    });

    test('a streamer that can not be reached is an error', () async {
      streamer.answer = (_) => throw DioException.connectionError(
        requestOptions: RequestOptions(),
        reason: 'Connection refused',
      );

      await expectLater(
        WhepSignaling(uri: uri, dio: dio).negotiate(createPeer),
        throwsA(isA<WebRtcSignalingException>().having((e) => e.message, 'message', contains('can not be reached'))),
      );
    });
  });

  group('camera-streamer', () {
    final uri = Uri.parse('http://printer.local/webcam/webrtc');

    test('asks for a stream, answers the offer of the streamer', () async {
      streamer.answer = (request) => (jsonDecode(request.body) as Map)['type'] == 'request'
          ? _Answer(
              200,
              jsonEncode({
                'type': 'offer',
                'id': 'abc',
                'sdp': 'v=0\r\ns=streamer offer\r\n',
                'iceServers': [
                  {
                    'urls': ['stun:stun.example.org:3478'],
                  },
                ],
              }),
            )
          : _Answer(200, '');
      final signaling = CameraStreamerSignaling(uri: uri, dio: dio);

      await signaling.negotiate(createPeer);

      expect(streamer.requests.map((r) => '${r.method} ${r.uri}').toSet(), {'POST http://printer.local/webcam/webrtc'});
      expect(streamer.requests.map((r) => jsonDecode(r.body)), [
        {'type': 'request', 'iceServers': null, 'keepAlive': true},
        {'type': 'answer', 'id': 'abc', 'sdp': 'answer to v=0\r\ns=streamer offer\r\n'},
      ]);
      expect(streamer.requests.first.headers['content-type'], 'application/json');
      // The servers the streamer names are the ones to use
      expect(iceServers.single, [
        {
          'urls': ['stun:stun.example.org:3478'],
        },
      ]);
    });

    test('an offer without ICE servers uses none', () async {
      streamer.answer = (request) =>
          _Answer(200, request.body.contains('request') ? jsonEncode({'type': 'offer', 'id': 1, 'sdp': 'v=0'}) : '{}');

      await CameraStreamerSignaling(uri: uri, dio: dio).negotiate(createPeer);

      expect(iceServers, [isEmpty]);
      expect((jsonDecode(streamer.requests.last.body) as Map)['id'], 1);
    });

    test('something else than an offer is an error, nothing is answered', () async {
      for (final body in ['{"error":"busy"}', 'not json', '{"type":"offer","sdp":"v=0"}']) {
        streamer
          ..requests.clear()
          ..answer = (_) => _Answer(200, body);

        await expectLater(
          CameraStreamerSignaling(uri: uri, dio: dio).negotiate(createPeer),
          throwsA(isA<WebRtcSignalingException>()),
          reason: body,
        );
        expect(streamer.requests, hasLength(1), reason: body);
      }
    });

    test('says what the streamer said if it turns the stream down', () async {
      streamer.answer = (_) => _Answer(503, 'no camera');

      await expectLater(
        CameraStreamerSignaling(uri: uri, dio: dio).negotiate(createPeer),
        throwsA(isA<WebRtcSignalingException>().having((e) => e.message, 'message', contains('503'))),
      );
    });
  });
}

typedef _Request = ({String method, Uri uri, Map<String, dynamic> headers, String body});

class _Answer {
  _Answer(this.status, this.body, [this.headers = const {}]);

  final int status;
  final String body;
  final Map<String, String> headers;
}

/// A webcam streamer: records the requests and answers them with [answer].
class _Streamer implements HttpClientAdapter {
  final List<_Request> requests = [];
  _Answer Function(_Request request) answer = (_) => _Answer(200, '');

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final body = requestStream == null ? <int>[] : [await for (final chunk in requestStream) ...chunk];
    final request = (method: options.method, uri: options.uri, headers: options.headers, body: utf8.decode(body));
    requests.add(request);
    final response = answer(request);
    return ResponseBody.fromString(
      response.body,
      response.status,
      headers: {
        for (final MapEntry(:key, :value) in response.headers.entries) key: [value],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// The phone: offers [offer], answers an offer with `answer to <offer>`.
class _Peer implements WebRtcPeer {
  _Peer(this.offer);

  final String offer;
  String? answer;

  @override
  Future<String> createOffer() async => offer;

  @override
  Future<String> acceptOffer(String offer) async => 'answer to $offer';

  @override
  Future<void> setAnswer(String answer) async => this.answer = answer;
}
