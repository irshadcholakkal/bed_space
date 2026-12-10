/// Outside the browser there is no web app to update.
void listenForUpdates(void Function(String json) onChange) =>
    onChange('{"state":"unavailable"}');
Future<String> checkForUpdate() async => 'unavailable';
Future<void> applyUpdate() async {}
