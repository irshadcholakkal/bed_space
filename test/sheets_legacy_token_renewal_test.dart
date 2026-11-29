import 'package:bed_space/data/services/google_sheets_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Outside Supabase mode, Sheets requests must not keep using the access
/// token the workspace opened with: Google expires it after about an hour.
void main() {
  var now = DateTime(2026, 11, 29, 9);
  var renewals = 0;
  String? Function() next = () => null;

  setUp(() {
    now = DateTime(2026, 11, 29, 9);
    renewals = 0;
    GoogleSheetsService.resetLegacyToken();
    GoogleSheetsService.clock = () => now;
    GoogleSheetsService.legacyRenew = () async {
      renewals++;
      return next();
    };
  });
  tearDown(GoogleSheetsService.resetLegacyToken);

  Future<List<String?>> requests(
      GoogleSheetsService sheets, List<Duration> gaps) async {
    final used = <String?>[];
    final client = MockClient((request) async {
      used.add(request.headers['Authorization']);
      return http.Response('{"values":[]}', 200);
    });
    await http.runWithClient(() async {
      for (final gap in gaps) {
        now = now.add(gap);
        await sheets.getBeds();
      }
    }, () => client);
    return used;
  }

  test('access is renewed silently before the hour is up', () async {
    var issued = 0;
    next = () => 'renewed-${++issued}';
    final sheets =
        GoogleSheetsService(accessToken: 'opening-token', sheetId: 'sheet');
    final used = await requests(sheets, const [
      Duration.zero,
      Duration(minutes: 30),
      Duration(minutes: 20), // 50 minutes after the first renewal
    ]);
    expect(used, ['Bearer renewed-1', 'Bearer renewed-1', 'Bearer renewed-2']);
    expect(renewals, 2);
  });

  test('renewed access is shared by later workspace instances', () async {
    next = () => 'renewed';
    await requests(GoogleSheetsService(accessToken: 'a', sheetId: 'sheet'),
        [Duration.zero]);
    final used = await requests(
        GoogleSheetsService(accessToken: 'b', sheetId: 'sheet'),
        [Duration.zero]);
    expect(used, ['Bearer renewed']);
    expect(renewals, 1);
  });

  test('without silent sign-in the given token is used and retried sparingly',
      () async {
    next = () => null;
    final sheets =
        GoogleSheetsService(accessToken: 'opening-token', sheetId: 'sheet');
    final used = await requests(sheets, const [
      Duration.zero,
      Duration(minutes: 1),
      Duration(minutes: 1),
      Duration(minutes: 4), // past the retry delay
    ]);
    expect(used, everyElement('Bearer opening-token'));
    expect(renewals, 2);
  });

  test('a failing renewal does not break requests', () async {
    GoogleSheetsService.legacyRenew = () async => throw StateError('plugin');
    final used = await requests(
        GoogleSheetsService(accessToken: 'opening-token', sheetId: 'sheet'),
        [Duration.zero]);
    expect(used, ['Bearer opening-token']);
  });
}
