import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/providers.dart';

/// Account actions. Verification uses emailed codes, so no deep links are needed.
class AuthService {
  AuthService(this._auth);
  final GoTrueClient _auth;

  String? get email => _auth.currentUser?.email;

  Future<void> signUp(String email, String password) => _auth.signUp(email: email.trim(), password: password);
  Future<void> signIn(String email, String password) =>
      _auth.signInWithPassword(email: email.trim(), password: password);
  Future<void> verifySignUp(String email, String code) =>
      _auth.verifyOTP(email: email.trim(), token: code, type: OtpType.signup);
  Future<void> resendCode(String email) => _auth.resend(email: email.trim(), type: OtpType.signup);
  Future<void> sendReset(String email) => _auth.resetPasswordForEmail(email.trim());
  Future<void> verifyReset(String email, String code) =>
      _auth.verifyOTP(email: email.trim(), token: code, type: OtpType.recovery);
  Future<void> setPassword(String password) => _auth.updateUser(UserAttributes(password: password));

  Future<void> changePassword(String current, String next) async {
    await _auth.signInWithPassword(email: email!, password: current);
    await setPassword(next);
  }

  Future<void> signOut() => _auth.signOut();
  Future<void> signOutEverywhere() => _auth.signOut(scope: SignOutScope.global);
}

final authServiceProvider = Provider<AuthService>((ref) => AuthService(ref.watch(supabaseProvider).auth));

/// True between entering a reset code and choosing the new password. The code already signs
/// the person in, so without this the router would skip past the password form.
class ResettingPassword extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool value) => state = value;
}

final resettingPassword = NotifierProvider<ResettingPassword, bool>(ResettingPassword.new);

String? validateEmail(String? v) => RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch((v ?? '').trim())
    ? null
    : 'Enter an email address like name@example.com';

String? validateNewPassword(String? v) =>
    (v ?? '').length >= 8 && RegExp('[A-Za-z]').hasMatch(v!) && RegExp(r'\d').hasMatch(v)
    ? null
    : 'Use at least 8 characters with letters and numbers';

String? validateUsername(String? v) => RegExp(r'^[a-z0-9_.]{3,24}$').hasMatch(v ?? '')
    ? null
    : '3 to 24 characters: lowercase letters, numbers, dots or underscores';
