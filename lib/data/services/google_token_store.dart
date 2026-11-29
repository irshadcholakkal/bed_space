import 'package:shared_preferences/shared_preferences.dart';

/// A Google token is reusable only for its signed-in account and must still be
/// validated with Google before opening the workspace.
///
/// Google's long-lived refresh token belongs on the server (see the
/// `refresh-google-session` function). It is kept here only while it is
/// waiting to be handed over: saved by an older app version, or when the
/// server could not be reached right after Google consent.
class GoogleTokenStore {
  static String _key(String userId) => 'bedspace_google_session_$userId';
  static String _pendingKey(String userId) => '${_key(userId)}_refresh';

  static Future<void> save(String userId, String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(userId), token);
  }

  static Future<String?> read(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_key(userId));
  }

  static Future<void> savePendingRefreshToken(
      String userId, String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pendingKey(userId), token);
  }

  static Future<String?> readPendingRefreshToken(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_pendingKey(userId));
    return token == null || token.isEmpty ? null : token;
  }

  static Future<void> clearPendingRefreshToken(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pendingKey(userId));
  }

  static Future<void> clear(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(userId));
    await prefs.remove(_pendingKey(userId));
  }
}
