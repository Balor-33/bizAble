import 'package:google_sign_in/google_sign_in.dart';

import 'api_client.dart';
import 'api_config.dart';

class SignedInUser {
  const SignedInUser({required this.id, required this.name, this.email, required this.isGuest});

  factory SignedInUser.fromJson(Map<String, dynamic> j) => SignedInUser(
    id: j['id'] as String,
    name: j['name'] as String,
    email: j['email'] as String?,
    isGuest: j['isGuest'] as bool,
  );

  final String id;
  final String name;
  final String? email;
  final bool isGuest;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'email': email, 'isGuest': isGuest};
}

/// Google sign-in, guest access and sign-out, on top of the API's tokens.
class AuthService {
  AuthService(this.api, {this.demo = false});

  final ApiClient api;

  /// The demo build signs in as the sample shop's owner without Google.
  final bool demo;
  bool _googleReady = false;

  /// Google sign-in needs the Android or iOS app; the web build uses dev sign-in.
  bool get googleAvailable {
    if (demo) return true;
    try {
      return GoogleSignIn.instance.supportsAuthenticate();
    } catch (_) {
      return false; // No Google sign-in on this platform (desktop, tests).
    }
  }

  Future<String> _googleIdToken() async {
    if (demo) return 'demo-google-id-token';
    if (!_googleReady) {
      await GoogleSignIn.instance.initialize(serverClientId: ApiConfig.googleWebClientId);
      _googleReady = true;
    }
    final GoogleSignInAccount account;
    try {
      account = await GoogleSignIn.instance.authenticate();
    } on GoogleSignInException catch (e) {
      final detail = e.description ?? '';
      // A setup problem (wrong SHA-1 or client ID) can also arrive as "canceled".
      final setup = detail.contains('28444') || detail.toLowerCase().contains('developer console');
      if (e.code == GoogleSignInExceptionCode.canceled && !setup) {
        throw ApiException(0, 'canceled', 'Sign-in was cancelled.');
      }
      throw ApiException(
        0,
        'google_failed',
        'Google sign-in did not work (${e.code.name}${detail.isEmpty ? '' : ': $detail'}).',
      );
    }
    final idToken = account.authentication.idToken;
    if (idToken == null) {
      throw ApiException(0, 'google_failed', 'Google did not confirm the sign-in. Please try again.');
    }
    return idToken;
  }

  Future<SignedInUser> _accept(dynamic data) async {
    await api.tokens.save(data['accessToken'] as String, data['refreshToken'] as String);
    return SignedInUser.fromJson((data['user'] as Map).cast<String, dynamic>());
  }

  /// Signed in from an earlier run, or null.
  Future<SignedInUser?> restore() async {
    await api.tokens.load();
    if (api.tokens.refreshToken == null) return null;
    try {
      final me = await api.get('/me');
      return SignedInUser.fromJson((me as Map).cast<String, dynamic>());
    } on ApiException catch (e) {
      if (e.status == 401) return null;
      rethrow;
    }
  }

  Future<SignedInUser> signInWithGoogle() async {
    final idToken = await _googleIdToken();
    return _accept(await api.postPublic('/auth/google', {'idToken': idToken}));
  }

  Future<SignedInUser> continueAsGuest() async {
    final deviceId = await api.tokens.deviceId();
    return _accept(await api.postPublic('/auth/guest', {'deviceId': deviceId}));
  }

  /// Keep a guest's data and sign in with Google from now on.
  Future<SignedInUser> upgradeGuest() async {
    final idToken = await _googleIdToken();
    return _accept(await api.post('/auth/guest/upgrade', {'idToken': idToken}));
  }

  Future<SignedInUser> devSignIn(String email, String name) async =>
      _accept(await api.postPublic('/auth/dev', {'email': email, 'name': name}));

  Future<void> signOut() async {
    final refresh = api.tokens.refreshToken;
    if (refresh != null) {
      try {
        await api.postPublic('/auth/logout', {'refreshToken': refresh});
      } on ApiException {
        // Signed out on this device either way.
      }
    }
    await api.tokens.clear();
    if (_googleReady) await GoogleSignIn.instance.signOut();
  }
}
