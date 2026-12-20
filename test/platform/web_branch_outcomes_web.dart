library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_permission_service_web.dart';
import 'package:foodsavr/utils/open_external_url_web.dart';

@JS('Promise.reject')
external JSPromise _promiseReject(JSAny? reason);

@JS('Promise.resolve')
external JSPromise _promiseResolve(JSAny? value);

const _testUri = 'https://example.test/contribute';

/// Replaces window.open for the current test and restores it afterwards.
void _stubWindowOpen(
  JSAny? result, {
  void Function(String url, String target)? onCall,
}) {
  final window = web.window as JSObject;
  final original = window.getProperty('open'.toJS);
  window.setProperty(
    'open'.toJS,
    ((String url, String target) {
      onCall?.call(url, target);
      return result;
    }).toJS,
  );
  addTearDown(() => window.setProperty('open'.toJS, original));
}

Future<void> openedContextReportsTrue() async {
  String? seenUrl;
  String? seenTarget;
  _stubWindowOpen(
    JSObject(),
    onCall: (url, target) {
      seenUrl = url;
      seenTarget = target;
    },
  );

  expect(await openExternalUrl(Uri.parse(_testUri)), isTrue);
  expect(seenUrl, _testUri);
  expect(seenTarget, '_blank');
}

Future<void> blockedOpenReportsFalse() async {
  _stubWindowOpen(null);

  expect(await openExternalUrl(Uri.parse(_testUri)), isFalse);
}

/// Replaces navigator.mediaDevices.getUserMedia for the current test and
/// restores it afterwards. [onCall] answers the 1-based call number.
void _stubGetUserMedia(JSPromise Function(int call) onCall) {
  final navigator = web.window.navigator as JSObject;
  final mediaDevices = navigator.getProperty('mediaDevices'.toJS) as JSObject;
  final original = mediaDevices.getProperty('getUserMedia'.toJS);
  var calls = 0;
  mediaDevices.setProperty(
    'getUserMedia'.toJS,
    ((JSAny? constraints) {
      calls += 1;
      return onCall(calls);
    }).toJS,
  );
  addTearDown(() => mediaDevices.setProperty('getUserMedia'.toJS, original));
}

JSObject _fakeStream() =>
    JSObject()..setProperty('getTracks'.toJS, (() => JSArray<JSAny?>()).toJS);

Future<void> domExceptionMapsByName() async {
  _stubGetUserMedia(
    (call) => _promiseReject(web.DOMException('denied', 'NotAllowedError')),
  );

  expect(
    await createCameraAccessPlatform().request(),
    CameraAccessStatus.denied,
  );
}

Future<void> primitiveReasonReportsItsCause() async {
  // A rejection reason is not always a DOMException: a primitive arrives as a
  // Dart value, and the branch must report the cause it carries.
  _stubGetUserMedia((call) => _promiseReject('NotAllowedError'.toJS));

  expect(
    await createCameraAccessPlatform().request(),
    CameraAccessStatus.denied,
  );
}

Future<void> namedObjectReportsItsName() async {
  final reason = JSObject()..setProperty('name'.toJS, 'TypeError'.toJS);
  _stubGetUserMedia((call) => _promiseReject(reason));

  expect(
    await createCameraAccessPlatform().request(),
    CameraAccessStatus.unsupported,
  );
}

Future<void> overconstrainedRetriesAndGrants() async {
  var calls = 0;
  _stubGetUserMedia((call) {
    calls = call;
    if (call == 1) {
      return _promiseReject(
        web.DOMException('no rear camera', 'OverconstrainedError'),
      );
    }
    return _promiseResolve(_fakeStream());
  });

  expect(
    await createCameraAccessPlatform().request(),
    CameraAccessStatus.granted,
  );
  expect(calls, 2);
}

Future<void> namelessReasonKeepsUnknownMapping() async {
  _stubGetUserMedia((call) => _promiseReject(JSObject()));

  expect(
    await createCameraAccessPlatform().request(),
    CameraAccessStatus.inUse,
  );
}
