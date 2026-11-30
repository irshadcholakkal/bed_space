import 'package:bed_space/presentation/screens/settings_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  const sheet = 'abc123';

  Future<(bool, List<(String, LaunchMode)>)> run(
      TargetPlatform platform, Set<String> works,
      {bool web = false}) async {
    final calls = <(String, LaunchMode)>[];
    final opened = await openGoogleSheet(sheet,
        platform: platform,
        isWeb: web,
        launch: (url, mode) async {
          calls.add(('$url', mode));
          if (mode == LaunchMode.externalNonBrowserApplication &&
              !works.contains('app')) {
            throw Exception('no app');
          }
          return works.contains(url.scheme == 'googlesheets'
                  ? 'scheme'
                  : mode == LaunchMode.externalNonBrowserApplication
                      ? 'app'
                      : 'browser');
        });
    return (opened, calls);
  }

  test('Android opens the Sheets app when it is installed', () async {
    final (opened, calls) = await run(TargetPlatform.android, {'app'});
    expect(opened, isTrue);
    expect(calls.single.$2, LaunchMode.externalNonBrowserApplication);
    expect(calls.single.$1,
        'https://docs.google.com/spreadsheets/d/abc123/edit');
  });

  test('Android falls back to the browser without the app', () async {
    final (opened, calls) = await run(TargetPlatform.android, {'browser'});
    expect(opened, isTrue);
    expect(calls.map((c) => c.$2), [
      LaunchMode.externalNonBrowserApplication,
      LaunchMode.externalApplication,
    ]);
  });

  test('iOS tries the app link, then the app scheme, then the browser',
      () async {
    final (opened, calls) = await run(TargetPlatform.iOS, {'browser'});
    expect(opened, isTrue);
    expect(calls.map((c) => c.$1.split(':').first),
        ['https', 'googlesheets', 'https']);

    final (byScheme, schemeCalls) = await run(TargetPlatform.iOS, {'scheme'});
    expect(byScheme, isTrue);
    expect(schemeCalls, hasLength(2));
  });

  test('the web opens the sheet in a new tab', () async {
    final (opened, calls) =
        await run(TargetPlatform.android, {'browser'}, web: true);
    expect(opened, isTrue);
    expect(calls.single.$2, LaunchMode.externalApplication);
  });

  test('reports failure when nothing can open it', () async {
    final (opened, _) = await run(TargetPlatform.android, {});
    expect(opened, isFalse);
  });
}
