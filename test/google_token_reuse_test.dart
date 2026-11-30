import 'dart:convert';

import 'package:bed_space/data/services/google_auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bed_space/data/services/google_token_store.dart';
import 'package:bed_space/data/services/google_sheets_service.dart';
import 'package:bed_space/presentation/widgets/error_info.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _permissions =
    'https://www.googleapis.com/auth/spreadsheets https://www.googleapis.com/auth/drive.file';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  stuckRenewalTests();
  setUp(() {
    GoogleAuthService.forgetAccessToken();
    GoogleAuthService.needsReconnect = false;
    SharedPreferences.setMockInitialValues({});
  });

  test('a checked token is reused without asking Google again', () async {
    var checks = 0;
    final auth = GoogleAuthService(httpClient: MockClient((_) async {
      checks++;
      return http.Response(
          jsonEncode({
            'email': 'owner@example.com',
            'scope': _permissions,
            'expires_in': '3600'
          }),
          200);
    }));
    for (var i = 0; i < 20; i++) {
      expect(
          await auth.validateGoogleToken('token-a', 'owner@example.com',
              margin: GoogleAuthService.renewalMargin),
          isTrue);
    }
    expect(checks, 1);
  });

  test('a token with less than five minutes left is renewed, not reused',
      () async {
    var checks = 0;
    final auth = GoogleAuthService(httpClient: MockClient((_) async {
      checks++;
      return http.Response(
          jsonEncode({
            'email': 'owner@example.com',
            'scope': _permissions,
            'expires_in': '200'
          }),
          200);
    }));
    // Still usable for a request on its own...
    expect(
        await auth.validateGoogleToken('token-b', 'owner@example.com'), isTrue);
    // ...but too close to expiry to keep reusing: renew instead, no network.
    expect(
        await auth.validateGoogleToken('token-b', 'owner@example.com',
            margin: GoogleAuthService.renewalMargin),
        isFalse);
    expect(checks, 1);
  });

  test('a token Google rejected is checked again after being forgotten',
      () async {
    var checks = 0;
    final auth = GoogleAuthService(httpClient: MockClient((_) async {
      checks++;
      return checks == 1
          ? http.Response(
              jsonEncode({
                'email': 'owner@example.com',
                'scope': _permissions,
                'expires_in': '3600'
              }),
              200)
          : http.Response('{"error":"invalid_token"}', 400);
    }));
    expect(
        await auth.validateGoogleToken('token-c', 'owner@example.com'), isTrue);
    GoogleAuthService.forgetAccessToken();
    expect(await auth.validateGoogleToken('token-c', 'owner@example.com'),
        isFalse);
    expect(checks, 2);
  });

  test(
      'an old server keeps the refresh token on the device and is not asked '
      'to store it on every request', () async {
    final auth = GoogleAuthService(
        httpClient: MockClient((_) async => http.Response(
            jsonEncode({
              'email': 'owner@example.com',
              'scope': _permissions,
              'expires_in': '3600'
            }),
            200)));
    final bodies = <Map<String, dynamic>>[];
    final token = await auth.renewWithServer(
        owner: 'owner',
        email: 'owner@example.com',
        handover: 'refresh-1',
        currentUser: () => 'owner',
        invoke: (body) async {
          bodies.add(body);
          // Servers from before the vault return no "stored" flag.
          return {'access_token': 'access-1'};
        });
    expect(token, 'access-1');
    expect(bodies.single['refresh_token'], 'refresh-1');
    expect(
        await GoogleTokenStore.readPendingRefreshToken('owner'), 'refresh-1');
  });

  Future<String?> renewFailing(GoogleAuthService auth, int status,
          [Object? details]) =>
      auth.renewWithServer(
          owner: 'owner',
          email: 'owner@example.com',
          handover: null,
          currentUser: () => 'owner',
          invoke: (_) async =>
              throw FunctionException(status: status, details: details));

  test('a Google or network outage keeps the owner connected', () async {
    final auth = GoogleAuthService();
    expect(await renewFailing(auth, 502, {'code': 'retry'}), isNull);
    expect(GoogleAuthService.needsReconnect, isFalse);
    expect(await renewFailing(auth, 500), isNull);
    expect(GoogleAuthService.needsReconnect, isFalse);
  });

  test('only a revoked Google access asks the owner to reconnect', () async {
    final auth = GoogleAuthService();
    expect(await renewFailing(auth, 410, {'code': 'google_reconnect'}), isNull);
    expect(GoogleAuthService.needsReconnect, isTrue);
    expect(auth.connectionError, contains('GOOGLE_REVOKED'));
  });

  test('a temporary failure is shown as retrying, not as expired', () {
    final retrying =
        describeError(GoogleConnectionError('x', needsReconnect: false));
    expect(retrying.kind, ErrorKind.googleBusy);
    expect(retrying.title, 'Reconnecting to Google');
    expect(
        describeError(GoogleConnectionError('x')).kind, ErrorKind.googleAccess);
  });
}

void stuckRenewalTests() {
  group('renewal that keeps failing', () {
    tearDown(() {
      GoogleAuthService.renewalFailingSince = null;
      GoogleAuthService.now = DateTime.now;
    });

    test('is a blip at first, then asks to reconnect', () async {
      var clock = DateTime(2026, 11, 30, 10);
      GoogleAuthService.now = () => clock;
      final auth = GoogleAuthService();
      Future<String?> fail() => auth.renewWithServer(
          owner: 'owner',
          email: 'owner@example.com',
          handover: null,
          currentUser: () => 'owner',
          invoke: (_) async => throw const FunctionException(status: 502));
      expect(await fail(), isNull);
      expect(GoogleAuthService.renewalStuck, isFalse);
      clock = clock.add(const Duration(minutes: 2));
      await fail();
      expect(GoogleAuthService.renewalStuck, isFalse);
      clock = clock.add(const Duration(minutes: 2));
      await fail();
      expect(GoogleAuthService.renewalStuck, isTrue);
    });

    test('a successful renewal clears it', () async {
      GoogleAuthService.renewalFailingSince = DateTime(2000);
      final auth = GoogleAuthService(
          httpClient: MockClient((_) async => http.Response(
              jsonEncode({
                'email': 'owner@example.com',
                'scope': _permissions,
                'expires_in': '3600'
              }),
              200)));
      await auth.renewWithServer(
          owner: 'owner',
          email: 'owner@example.com',
          handover: null,
          currentUser: () => 'owner',
          invoke: (_) async => {'access_token': 'fresh', 'stored': true});
      expect(GoogleAuthService.renewalFailingSince, isNull);
      expect(GoogleAuthService.renewalStuck, isFalse);
    });
  });
}
