import 'package:bed_space/data/repositories/sync_worker.dart';
import 'package:bed_space/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Workmanager callback starts in a fresh isolate without main()'s setup.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SyncWorker.isOffline = () async => false;
  });

  test('background sync completes without a workspace instead of crashing',
      () async {
    expect(await runBackgroundSync().timeout(const Duration(seconds: 10)),
        isFalse);
  });

  test('background sync reports offline devices as not done', () async {
    SyncWorker.isOffline = () async => true;
    expect(await runBackgroundSync(), isFalse);
  });
}
