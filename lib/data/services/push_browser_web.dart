import 'dart:js_interop';

@JS('bedspacePushState')
external JSPromise<JSString> _state();
@JS('bedspaceEnablePush')
external JSPromise<JSString> _enable(JSString publicKey);
@JS('bedspaceDisablePush')
external JSPromise<JSString> _disable();

@JS('bedspaceTimeZone')
external JSString _timeZone();

/// on, off, denied, install or unsupported. See web/pwa.js.
Future<String> pushState() async {
  try {
    return (await _state().toDart).toDart;
  } catch (_) {
    return 'unsupported';
  }
}

/// Asks permission and subscribes; the subscription as JSON, or '' if the
/// owner said no.
Future<String> enablePush(String publicKey) async =>
    (await _enable(publicKey.toJS).toDart).toDart;

/// Unsubscribes this browser; its endpoint, or '' if it had none.
Future<String> disablePush() async {
  try {
    return (await _disable().toDart).toDart;
  } catch (_) {
    return '';
  }
}

String browserTimeZone() {
  try {
    return _timeZone().toDart;
  } catch (_) {
    return 'Asia/Dubai';
  }
}
