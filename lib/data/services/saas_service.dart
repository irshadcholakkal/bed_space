import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:async';
import 'app_currency.dart';
import 'auth_callback_error.dart';
import 'google_token_store.dart';
import '../../presentation/routing/app_routes.dart';

class SaasService {
  static const url = String.fromEnvironment('SUPABASE_URL');
  static const publicKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static bool get configured => url.isNotEmpty && publicKey.isNotEmpty;
  static SupabaseClient get client => Supabase.instance.client;
  static String? get userId => configured ? client.auth.currentUser?.id : null;
  static String? startupAuthError;

  /// An invited employee signed in with the temporary password their
  /// employer gave them, and must choose their own before anything else.
  /// Set by the server (app metadata), so it cannot be skipped.
  static bool get mustChangePassword =>
      configured &&
      client.auth.currentUser?.appMetadata['must_change_password'] == true;

  /// True after opening a password-reset link: ask for a new password.
  static bool passwordRecovery = false;
  static StreamSubscription<dynamic>? _googleSessionSubscription;
  static String get authRedirectUrl => callbackFor(Uri.base).toString();
  static Uri callbackFor(Uri page) => page.resolve(
      page.path == '/app' || page.path.startsWith('/app/') ? '/app/' : '/');

  static Future<void> initialize() async {
    // Capture before the SDK consumes/clears OAuth URL parameters.
    startupAuthError = authCallbackError(Uri.base);
    if (configured) {
      await Supabase.initialize(
          url: url,
          publishableKey: publicKey,
          authOptions: const FlutterAuthClientOptions(
              persistSession: true, autoRefreshToken: true));
      await _rememberGoogleTokens(client.auth.currentSession);
      await AppSessionRoute.restore(userId);
      await _googleSessionSubscription?.cancel();
      _googleSessionSubscription =
          client.auth.onAuthStateChange.listen((state) {
        if (state.event == AuthChangeEvent.passwordRecovery) {
          passwordRecovery = true;
        }
        if (state.event == AuthChangeEvent.signedIn) {
          unawaited(AppCurrency.load());
        }
        unawaited(_rememberGoogleTokens(state.session,
            newSignIn: state.event == AuthChangeEvent.signedIn));
        unawaited(AppSessionRoute.restore(state.session?.user.id));
      }, onError: (Object _) {});
    }
  }

  static const _teamSignInKey = 'bedspace_team_google_sign_in';

  /// Marks the next Google sign-in as a team member's (name and email only),
  /// so its limited token never replaces the person's own Sheets connection.
  static Future<void> markTeamSignIn() async {
    try {
      await (await SharedPreferences.getInstance())
          .setInt(_teamSignInKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {/* Worst case the owner reconnects Google once. */}
  }

  /// Set once this page load came back from a team sign-in.
  static bool _teamSession = false;

  static Future<bool> _takeTeamSignIn() async {
    if (_teamSession) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final at = prefs.get(_teamSignInKey);
      if (at == null) return false;
      await prefs.remove(_teamSignInKey);
      // Only a sign-in started in the last 10 minutes; a cancelled one must
      // not affect a later owner sign-in.
      return _teamSession = at is int &&
          DateTime.now().millisecondsSinceEpoch - at <
              const Duration(minutes: 10).inMilliseconds;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _rememberGoogleTokens(Session? session,
      {bool newSignIn = false}) async {
    if (session == null) return;
    if (session.providerToken?.isNotEmpty == true && await _takeTeamSignIn()) {
      return; // A team sign-in: keep the person's own Google connection.
    }
    try {
      if (session.providerToken?.isNotEmpty == true &&
          (newSignIn || await GoogleTokenStore.read(session.user.id) == null)) {
        await GoogleTokenStore.save(session.user.id, session.providerToken!);
      }
      // Held only until GoogleAuthService hands it to the server (seconds
      // after sign-in); Supabase drops it from the session on refresh.
      if (newSignIn && session.providerRefreshToken?.isNotEmpty == true) {
        await GoogleTokenStore.savePendingRefreshToken(
            session.user.id, session.providerRefreshToken!);
      }
    } catch (_) {
      // A storage failure must not discard an otherwise valid account session.
    }
  }
}
