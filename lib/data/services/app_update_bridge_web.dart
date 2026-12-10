import 'dart:js_interop';

// Defined in web/pwa.js.
@JS('bedspaceOnUpdate')
external void _onUpdate(JSFunction listener);
@JS('bedspaceCheckForUpdate')
external JSPromise<JSString> _check();
@JS('bedspaceApplyUpdate')
external JSPromise<JSString> _apply();

void listenForUpdates(void Function(String json) onChange) {
  try {
    _onUpdate(((JSString json) => onChange(json.toDart)).toJS);
  } catch (_) {
    // pwa.js missing (development build): there is nothing to update.
    onChange('{"state":"unavailable"}');
  }
}

Future<String> checkForUpdate() async {
  try {
    return (await _check().toDart).toDart;
  } catch (_) {
    return 'unavailable';
  }
}

Future<void> applyUpdate() async {
  try {
    await _apply().toDart;
  } catch (_) {
    // The page reloads when the update applies; nothing else to do here.
  }
}
