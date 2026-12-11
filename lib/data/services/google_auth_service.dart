/// Google sign-in and Google API access for the signed-in account.
///
/// Two modes, chosen at build time by [SaasService.configured]:
/// - **Supabase (default for the PWA):** Supabase owns the account session and
///   Google OAuth. Google's refresh token is handed to the
///   `refresh-google-session` Edge Function, which keeps it encrypted
///   server-side; this device only receives short-lived access tokens, each
///   validated against Google (account email and Sheets/Drive scopes).
/// - **Legacy (no Supabase configured):** the `google_sign_in` plugin signs in
///   directly on the device; there is no server and no shared account.
library;

import 'package:google_sign_in/google_sign_in.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'saas_service.dart';
import 'google_token_store.dart';
import 'google_sheets_service.dart';

class GoogleAuthService {
  GoogleAuthService({http.Client? httpClient}) : _httpClient = httpClient;
  final http.Client? _httpClient;
  String? connectionError;
  String? get accountUserId => SaasService.userId;
  static final Map<String, Future<String?>> _renewals = {};
  static final Map<String, (String, DateTime)> _validated = {};
  static const List<String> _scopes = [
    'openid',
    'email',
    'profile',
    'https://www.googleapis.com/auth/spreadsheets',
    'https://www.googleapis.com/auth/drive.file',
  ];

  late final GoogleSignIn _googleSignIn = GoogleSignIn(
    clientId: const String.fromEnvironment('GOOGLE_CLIENT_ID').isEmpty
        ? null
        : const String.fromEnvironment('GOOGLE_CLIENT_ID'),
    scopes: _scopes,
  );

  /// Sign in with Google
  /// Returns access token for Google Sheets API
  Future<String?> signIn() async {
    if (SaasService.configured) {
      const callback = String.fromEnvironment('SUPABASE_AUTH_REDIRECT_URL');
      if (!kIsWeb && callback.isEmpty) {
        throw StateError('Configure SUPABASE_AUTH_REDIRECT_URL for this app.');
      }
      final launched = await SaasService.client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: kIsWeb ? SaasService.authRedirectUrl : callback,
        scopes: _scopes.join(' '),
        queryParams: const {'prompt': 'consent', 'access_type': 'offline'},
      );
      if (!launched) throw StateError('Could not open Google sign-in.');
      return null; // Completion arrives through the Supabase auth callback.
    }
    if (kIsWeb && const String.fromEnvironment('GOOGLE_CLIENT_ID').isEmpty) {
      throw StateError('Google sign-in is not configured. Set GOOGLE_CLIENT_ID '
          'in Cloudflare Pages Environment Variables to your web OAuth client ID, then redeploy.');
    }
    try {
      final GoogleSignInAccount? account = await _googleSignIn.signIn();
      if (account == null) return null;

      final GoogleSignInAuthentication auth = await account.authentication;
      return auth.accessToken;
    } catch (e) {
      throw Exception('Failed to sign in: $e');
    }
  }

  /// Google sign-in for team members. Asks only for name and email: an
  /// employee works in the owner's spreadsheet through Bedspace and never
  /// grants access to their own Sheets or Drive (so Google shows no
  /// sensitive-data warning). The page returns through the auth callback.
  Future<void> signInForEmployee() async {
    if (!SaasService.configured) {
      throw StateError('Team sign-in is not configured for this app.');
    }
    const callback = String.fromEnvironment('SUPABASE_AUTH_REDIRECT_URL');
    final launched = await SaasService.client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: kIsWeb ? SaasService.authRedirectUrl : callback,
      scopes: 'openid email profile',
      queryParams: const {'prompt': 'select_account'},
    );
    if (!launched) throw StateError('Could not open Google sign-in.');
  }

  /// Attempt silent sign-in (no UI). Returns access token if successful.
  Future<String?> signInSilently() async {
    connectionError = null;
    final owner = accountUserId;
    if (SaasService.configured && owner != null) {
      return restoreForAccount(
          owner,
          () => _restoreGoogleSession().timeout(const Duration(seconds: 60),
                  onTimeout: () {
                connectionError =
                    'Google authorization timed out. Retry or reconnect Google. Reference: GOOGLE_TIMEOUT';
                return null;
              }));
    }
    return _restoreGoogleSession().timeout(const Duration(seconds: 60),
        onTimeout: () {
      connectionError =
          'Google authorization timed out. Retry or reconnect Google. Reference: GOOGLE_TIMEOUT';
      return null;
    });
  }

  @visibleForTesting
  Future<String?> restoreForAccount(
      String owner, Future<String?> Function() restore) {
    return _renewals.putIfAbsent(
        owner,
        () => restore().whenComplete(() {
              // Do not return remove(): its value is this very Future. Returning it
              // from whenComplete makes the renewal wait for its own completion.
              _renewals.remove(owner);
            }));
  }

  Future<String?> _restoreGoogleSession() async {
    if (SaasService.configured) {
      // Supabase refreshes its own JWT, but not Google's provider token.
      final session = SaasService.client.auth.currentSession;
      if (session == null) return null;
      // Google's long-lived refresh token goes to the server, never to local
      // storage. Supabase only keeps it in the session until its next refresh,
      // so hand a new one over straight away (once per app run).
      final fresh = session.providerRefreshToken;
      if (fresh != null && fresh.isNotEmpty && !_handedOver.contains(fresh)) {
        final token = await _renewGoogleAccess(session, handover: fresh);
        if (token != null) return token;
      }
      // Reuse an access token while it has a few minutes left. Every Sheets
      // request asks for a token; renewing each time made syncing slow and
      // turned any brief network hiccup into "Google connection expired".
      final candidates = <String>{
        // The callback token contains the permissions just granted by Google.
        if (session.providerToken?.isNotEmpty == true) session.providerToken!,
        if (await GoogleTokenStore.read(session.user.id)
            case final String cached)
          cached,
      };
      for (final token in candidates) {
        if (await _validGoogleToken(token, session.user.email,
            margin: renewalMargin)) {
          if (SaasService.userId != session.user.id) return null;
          await GoogleTokenStore.save(session.user.id, token);
          return token;
        }
      }
      // About to expire (or rejected): renew. A refresh token still kept on
      // this device (older server, or not yet handed over) goes along.
      final renewed = await _renewGoogleAccess(session,
          handover:
              await GoogleTokenStore.readPendingRefreshToken(session.user.id));
      if (renewed != null) return renewed;
      // Renewal failed for now (offline, server busy): keep working with a
      // token that has not expired yet instead of asking to reconnect.
      for (final token in candidates) {
        if (_stillValid(token, session.user.email)) return token;
      }
      return null;
    }
    if (kIsWeb && const String.fromEnvironment('GOOGLE_CLIENT_ID').isEmpty) {
      return null;
    }
    try {
      final GoogleSignInAccount? account = await _googleSignIn.signInSilently();
      if (account == null) return null;

      final GoogleSignInAuthentication auth = await account.authentication;
      return auth.accessToken;
    } catch (e) {
      return null;
    }
  }

  /// Refresh tokens this app run has already handed to the server.
  static final Set<String> _handedOver = {};

  /// Access tokens are renewed when less than this is left (they last an hour).
  static const renewalMargin = Duration(minutes: 5);

  /// True only when Google refused this account's access (revoked, expired
  /// consent, missing permissions). Network or server trouble never sets
  /// it: access then resumes on its own and the owner stays connected until
  /// they sign out.
  static bool needsReconnect = false;

  /// When server renewal started failing (and has not succeeded since).
  /// A renewal failing for minutes is not a blip, so the app asks to
  /// reconnect instead of retrying quietly forever.
  static DateTime? renewalFailingSince;
  static const renewalGiveUpAfter = Duration(minutes: 3);
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// True when renewal has failed for longer than [renewalGiveUpAfter].
  static bool get renewalStuck {
    final since = renewalFailingSince;
    return since != null && now().difference(since) >= renewalGiveUpAfter;
  }

  bool _stillValid(String token, String? email) {
    final cached = email == null ? null : _validated[email];
    return cached != null &&
        cached.$1 == token &&
        DateTime.now().isBefore(cached.$2);
  }

  /// Drops the remembered access token, e.g. after Google rejected it, so the
  /// next request renews instead of reusing it.
  static void forgetAccessToken() => _validated.clear();

  /// Ask the server for a short-lived Google access token. With [handover],
  /// that refresh token is first saved server-side and dropped locally.
  Future<String?> _renewGoogleAccess(Session session, {String? handover}) =>
      renewWithServer(
        owner: session.user.id,
        email: session.user.email,
        handover: handover,
        currentUser: () => SaasService.userId,
        invoke: (body) async {
          if (session.isExpired) {
            await SaasService.client.auth
                .refreshSession()
                .timeout(const Duration(seconds: 8));
          }
          if (SaasService.userId != session.user.id) return null;
          final response = await SaasService.client.functions
              .invoke('refresh-google-session', body: body)
              .timeout(const Duration(seconds: 25));
          return Map<String, dynamic>.from(response.data as Map);
        },
      );

  @visibleForTesting
  Future<String?> renewWithServer({
    required String owner,
    required String? email,
    required String? handover,
    required String? Function() currentUser,
    required Future<Map<String, dynamic>?> Function(Map<String, dynamic> body)
        invoke,
  }) async {
    var stored = false;
    try {
      final result =
          await invoke({if (handover != null) 'refresh_token': handover});
      if (result == null || currentUser() != owner) return null;
      if (handover != null) {
        if (result['stored'] == true) {
          stored = true;
          _handedOver.add(handover);
          await GoogleTokenStore.clearPendingRefreshToken(owner);
        } else {
          // The server predates the vault: keep the token so renewal works.
          _handedOver.add(handover);
          final rotated = result['refresh_token'] as String?;
          await GoogleTokenStore.savePendingRefreshToken(
              owner, rotated?.isNotEmpty == true ? rotated! : handover);
          stored = true;
        }
      }
      final token = result['access_token'] as String?;
      if (token == null || currentUser() != owner) return null;
      if (!await _validGoogleToken(token, email) || currentUser() != owner) {
        return null;
      }
      await GoogleTokenStore.save(owner, token);
      needsReconnect = false;
      renewalFailingSince = null;
      return token;
    } on FunctionException catch (error) {
      renewalFailingSince ??= now();
      final details = error.details;
      // 400: nothing saved to renew with. 410: Google refused the saved token.
      needsReconnect = error.status == 410 ||
          (details is Map && details['code'] == 'google_reconnect') ||
          (error.status == 400 &&
              !(details is Map && details['code'] == 'retry'));
      connectionError = switch (error.status) {
        400 =>
          'Google did not return storage credentials. Reconnect Google Sheets & Drive. Reference: GOOGLE_CREDENTIALS',
        410 =>
          'Google access was revoked or has expired. Reconnect Google Sheets & Drive. Reference: GOOGLE_REVOKED',
        404 =>
          'Google renewal is not deployed. Reconnect Google or ask the administrator to deploy refresh-google-session. Reference: GOOGLE_RENEW_DEPLOY',
        503 =>
          'Automatic Google renewal is not configured. Reconnect Google or ask the administrator to configure the Google OAuth credentials. Reference: GOOGLE_RENEW_CONFIG',
        401 =>
          'Your account session needs renewal. Sign in again. Reference: GOOGLE_RENEW_SESSION',
        _ =>
          'Google could not be reached right now. Bedspace will retry automatically. Reference: GOOGLE_RENEW_RETRY',
      };
      return null;
    } on TimeoutException {
      renewalFailingSince ??= now();
      connectionError =
          'Google renewal timed out. Retry or reconnect Google. Reference: GOOGLE_TIMEOUT';
      return null;
    } catch (_) {
      renewalFailingSince ??= now();
      connectionError ??=
          'Google access could not be renewed. Reconnect Google Sheets & Drive. Reference: GOOGLE_RENEW_FAILED';
      // Keep the app's account session. Only Google may need reconnecting.
      return null;
    } finally {
      // Not handed over (offline, server error): keep it until the next try,
      // because Supabase drops it from the session on its next refresh.
      if (handover != null && !stored && currentUser() == owner) {
        await GoogleTokenStore.savePendingRefreshToken(owner, handover);
      }
    }
  }

  Future<bool> _validGoogleToken(String token, String? email,
          {Duration margin = Duration.zero}) =>
      validateGoogleToken(token, email, margin: margin);

  /// True when [token] belongs to [email], has both permissions, and has more
  /// than [margin] left. A token checked earlier is answered from memory.
  @visibleForTesting
  Future<bool> validateGoogleToken(String token, String? email,
      {Duration margin = Duration.zero}) async {
    final cached = email == null ? null : _validated[email];
    if (cached != null && cached.$1 == token) {
      if (DateTime.now().add(margin).isBefore(cached.$2)) return true;
      // Known and nearly expired: renew rather than ask Google again.
      if (margin > Duration.zero) return false;
    }
    try {
      final uri = Uri.https(
          'oauth2.googleapis.com', '/tokeninfo', {'access_token': token});
      final response = await (_httpClient?.get(uri) ?? http.get(uri))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        connectionError =
            'Google access has expired or was revoked. Reconnect Google. Reference: GOOGLE_TOKEN';
        return false;
      }
      final info = jsonDecode(response.body) as Map<String, dynamic>;
      final scopes = (info['scope'] as String? ?? '').split(' ');
      final valid = _scopes.skip(3).every(scopes.contains) &&
          email != null &&
          (info['email'] as String?)?.trim().toLowerCase() ==
              email.trim().toLowerCase() &&
          (int.tryParse('${info['expires_in']}') ?? 0) > 60 + margin.inSeconds;
      if (valid) {
        connectionError = null;
        _validated[email] = (
          token,
          DateTime.now().add(Duration(
              seconds: (int.tryParse('${info['expires_in']}') ?? 0) - 60))
        );
      } else if (!_scopes.skip(3).every(scopes.contains)) {
        needsReconnect = true;
        connectionError =
            'Google did not grant both Sheets and Drive permissions. Reconnect Google and select both permissions on the consent screen. Reference: GOOGLE_SCOPES';
      } else if (email == null ||
          (info['email'] as String?)?.trim().toLowerCase() !=
              email.trim().toLowerCase()) {
        needsReconnect = true;
        connectionError =
            'Connect the same Google email used to sign in to this account. Reference: GOOGLE_ACCOUNT';
      } else {
        connectionError =
            'Google access has expired. Reconnect Google. Reference: GOOGLE_TOKEN';
      }
      return valid;
    } catch (_) {
      connectionError =
          'Could not verify Google permissions. Check your connection and retry. Reference: GOOGLE_VERIFY';
      return false;
    }
  }

  /// Sign out
  Future<void> signOut() async {
    if (SaasService.configured) {
      final userId = SaasService.userId;
      await SaasService.client.auth.signOut();
      _validated.clear();
      needsReconnect = false;
      renewalFailingSince = null;
      if (userId != null) await GoogleTokenStore.clear(userId);
      return;
    }
    GoogleSheetsService.resetLegacyToken();
    await _googleSignIn.signOut();
  }

  /// Check if user is signed in
  Future<bool> isSignedIn() async {
    if (SaasService.configured) return SaasService.userId != null;
    return await _googleSignIn.isSignedIn();
  }

  /// Get current user account
  Future<GoogleSignInAccount?> getCurrentUser() async {
    return _googleSignIn.currentUser;
  }

  /// Get current user email
  Future<String?> getCurrentUserEmail() async {
    if (SaasService.configured) {
      return SaasService.client.auth.currentUser?.email;
    }
    final account = await getCurrentUser();
    return account?.email;
  }
}
