import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:http/http.dart' as http;

import '../../data/services/google_sheets_service.dart';

enum ErrorKind {
  offline,
  timeout,
  googleAccess,
  googleBusy,
  google,
  notFound,
  input,
  unknown
}

/// A failure described for people, not developers: what happened, what it
/// means for their data, and what (if anything) they should do.
class ErrorInfo {
  final ErrorKind kind;
  final String title;
  final String message;
  final IconData icon;

  /// The original error text, for "Technical details" and support requests.
  final String details;

  const ErrorInfo(this.kind, this.title, this.message, this.icon, this.details);

  /// True when the app will simply retry by itself once things recover.
  bool get isTransient =>
      kind == ErrorKind.offline ||
      kind == ErrorKind.timeout ||
      kind == ErrorKind.googleBusy;
}

const _prefixes = [
  'Exception: ',
  'Bad state: ',
  'Invalid argument(s): ',
  'Unsupported operation: ',
  'StateError: ',
];

String _clean(String text) {
  var value = text.trim();
  for (var changed = true; changed;) {
    changed = false;
    for (final prefix in _prefixes) {
      if (value.startsWith(prefix)) {
        value = value.substring(prefix.length).trim();
        changed = true;
      }
    }
  }
  return value;
}

/// Turns an exception, or an error string stored by a bloc, into [ErrorInfo].
ErrorInfo describeError(Object? error) {
  final raw = error?.toString() ?? '';
  final text = _clean(raw);
  final lower = raw.toLowerCase();

  ErrorInfo info(ErrorKind kind, String title, String message, IconData icon) =>
      ErrorInfo(kind, title, message, icon, raw);

  const offline = (
    'You are offline',
    'Your changes are saved on this device and will sync when you are back online.',
  );

  if (error is GoogleConnectionError && !error.needsReconnect) {
    return info(
        ErrorKind.googleBusy,
        'Reconnecting to Google',
        'Your changes are saved on this device and will sync automatically. You stay signed in.',
        CupertinoIcons.arrow_2_circlepath);
  }
  if (error is GoogleConnectionError ||
      lower.contains('google connection needs renewal') ||
      lower.contains('workspace account changed')) {
    return info(
        ErrorKind.googleAccess,
        'Reconnect Google',
        'Google access has expired. Your data is safe on this device. Reconnect Google in Settings to resume syncing.',
        CupertinoIcons.person_crop_circle_badge_exclam);
  }
  if (error is SheetsApiException) {
    return switch (error.statusCode) {
      401 || 403 => info(
          ErrorKind.googleAccess,
          'Google access needed',
          'Bedspace can no longer open your spreadsheet. Reconnect Google in Settings.',
          CupertinoIcons.lock),
      404 => info(
          ErrorKind.notFound,
          'Spreadsheet not found',
          'Your workspace spreadsheet was moved or deleted in Google Drive.',
          CupertinoIcons.doc_text_search),
      429 => info(
          ErrorKind.googleBusy,
          'Google is busy',
          'Too many requests right now. Bedspace will retry in a moment.',
          CupertinoIcons.hourglass),
      _ when error.statusCode >= 500 => info(
          ErrorKind.googleBusy,
          'Google Sheets is having trouble',
          'Showing saved data. Bedspace will retry automatically.',
          CupertinoIcons.cloud),
      _ => info(
          ErrorKind.google,
          'Google Sheets rejected a change',
          'One change could not be saved to your spreadsheet.',
          CupertinoIcons.exclamationmark_triangle),
    };
  }
  if (error is TimeoutException ||
      lower.contains('timeoutexception') ||
      lower.contains('timed out')) {
    return info(
        ErrorKind.timeout,
        'Taking longer than usual',
        'Showing saved data. Bedspace will keep trying in the background.',
        CupertinoIcons.hourglass);
  }
  if (error is http.ClientException ||
      lower.contains('socketexception') ||
      lower.contains('clientexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('xmlhttprequest error') ||
      lower.contains('failed to fetch') ||
      lower.contains('network is unreachable')) {
    return info(
        ErrorKind.offline, offline.$1, offline.$2, CupertinoIcons.wifi_slash);
  }
  if (lower.contains('google sync is pending')) {
    return info(
        ErrorKind.offline,
        'Waiting to sync',
        'Your changes are saved on this device and will sync automatically.',
        CupertinoIcons.arrow_2_circlepath);
  }
  if (lower.contains('failed to write to sheet') ||
      lower.contains('failed to append to sheet') ||
      lower.contains('failed to read from sheet')) {
    return info(
        ErrorKind.google,
        'Google Sheets is unavailable',
        'Showing saved data. Bedspace will retry automatically.',
        CupertinoIcons.cloud);
  }
  // Messages thrown deliberately by the app (validation, rules) are already
  // written for people; show them without the exception prefix.
  final readable = text.isNotEmpty &&
      text.length <= 160 &&
      !text.contains('{') &&
      !text.contains('#0') &&
      !lower.contains('null check') &&
      !lower.contains('is not a subtype');
  if (readable) {
    return info(ErrorKind.input, 'That did not work', text,
        CupertinoIcons.exclamationmark_circle);
  }
  return info(
      ErrorKind.unknown,
      'Something went wrong',
      'Please try again. If it keeps happening, share the technical details with support.',
      CupertinoIcons.exclamationmark_triangle);
}

/// One line for inline form errors and snackbars: the app's own validation
/// message as written, otherwise "What happened. What it means."
String friendlyMessage(Object? error) {
  final info = describeError(error);
  return info.kind == ErrorKind.input
      ? info.message
      : '${info.title}. ${info.message}';
}
