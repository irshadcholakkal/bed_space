import 'dart:convert';

import 'package:bed_space/data/services/google_auth_service.dart';
import 'package:bed_space/data/services/google_token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const owner = 'owner-id';
const email = 'owner@example.com';

GoogleAuthService service() => GoogleAuthService(
    httpClient: MockClient((_) async => http.Response(
        jsonEncode({
          'email': email,
          'expires_in': '3500',
          'scope': 'https://www.googleapis.com/auth/spreadsheets '
              'https://www.googleapis.com/auth/drive.file',
        }),
        200)));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<String?> renew(
    Future<Map<String, dynamic>?> Function(Map<String, dynamic> body) invoke, {
    String? handover,
  }) =>
      service().renewWithServer(
          owner: owner,
          email: email,
          handover: handover,
          currentUser: () => owner,
          invoke: invoke);

  test('a handed-over refresh token is removed from the device once stored',
      () async {
    await GoogleTokenStore.savePendingRefreshToken(owner, 'refresh-1');
    final sent = <Map<String, dynamic>>[];
    final token = await renew((body) async {
      sent.add(body);
      return {'access_token': 'access-1', 'stored': true};
    }, handover: 'refresh-1');
    expect(token, 'access-1');
    expect(sent.single, {'refresh_token': 'refresh-1'});
    expect(await GoogleTokenStore.readPendingRefreshToken(owner), isNull);
    expect(await GoogleTokenStore.read(owner), 'access-1');
  });

  test('routine renewals send no refresh token', () async {
    final sent = <Map<String, dynamic>>[];
    expect(
        await renew((body) async {
          sent.add(body);
          return {'access_token': 'access-2', 'stored': true};
        }),
        'access-2');
    expect(sent.single, isEmpty);
  });

  test('a failed hand-over keeps the token for the next attempt', () async {
    final token = await renew((_) async {
      throw const FunctionException(status: 502);
    }, handover: 'refresh-2');
    expect(token, isNull);
    expect(await GoogleTokenStore.readPendingRefreshToken(owner), 'refresh-2');
  });

  test('a server without the vault keeps renewal working as before', () async {
    final token = await renew(
        (_) async => {'access_token': 'access-3', 'refresh_token': 'rotated'},
        handover: 'refresh-3');
    expect(token, 'access-3');
    expect(await GoogleTokenStore.readPendingRefreshToken(owner), 'rotated');
  });

  test('a missing server-side connection asks the owner to reconnect',
      () async {
    final auth = service();
    final token = await auth.renewWithServer(
        owner: owner,
        email: email,
        handover: null,
        currentUser: () => owner,
        invoke: (_) async => throw const FunctionException(status: 400));
    expect(token, isNull);
    expect(auth.connectionError, contains('GOOGLE_CREDENTIALS'));
  });
}
