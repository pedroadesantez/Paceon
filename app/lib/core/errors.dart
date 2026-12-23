import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

bool isOffline(Object e) =>
    e is SocketException ||
    e is TimeoutException ||
    e is AuthRetryableFetchException ||
    e.toString().contains('ClientException') ||
    e.toString().contains('SocketException');

/// What to tell the athlete: what happened and, where there is one, the way out.
String describeError(Object e) {
  if (isOffline(e)) return 'Paceon could not be reached. Check your connection and try again.';
  if (e is AuthException) {
    return switch (e.code) {
      'invalid_credentials' => 'That email and password do not match.',
      'email_not_confirmed' => 'Confirm your email first. We can send you a new code.',
      'user_already_exists' || 'email_exists' => 'An account with this email already exists. Sign in instead.',
      'otp_expired' => 'That code is wrong or has expired. Ask for a new one.',
      'over_email_send_rate_limit' || 'over_request_rate_limit' => 'Too many attempts. Wait a minute and try again.',
      'weak_password' => 'Use at least 8 characters with letters and numbers.',
      'same_password' => 'Choose a password you have not used before.',
      _ => e.message,
    };
  }
  if (e is PostgrestException) {
    // These codes carry messages written for people in the database functions.
    if (e.code == 'P0429' || e.code == '22023' || e.code == 'P0002') return e.message;
    if (e.code == '42501') {
      return e.message.contains('policy') || e.message.contains('permission')
          ? 'You do not have access to this.'
          : e.message;
    }
    if (e.code == '23505') return 'That already exists.';
    if (e.code == '23514') return 'Some of the details are not valid. Check them and try again.';
  }
  if (e is StorageException) return 'The photo could not be uploaded. Try again.';
  return 'Something went wrong. Try again.';
}
