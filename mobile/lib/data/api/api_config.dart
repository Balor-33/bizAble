import 'package:flutter/foundation.dart';

/// Where the app finds the BizAble backend.
///
/// Pass `--dart-define=API_BASE_URL=https://bizable-api.onrender.com` for a
/// deployed server. The defaults reach a backend on this computer: the
/// Android emulator sees it as 10.0.2.2.
abstract final class ApiConfig {
  static const _fromBuild = String.fromEnvironment('API_BASE_URL');

  static String get baseUrl {
    if (_fromBuild.isNotEmpty) return _fromBuild;
    if (kIsWeb) return 'http://localhost:8000';
    if (defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:8000';
    return 'http://localhost:8000';
  }

  /// The Google OAuth **Web** client ID. Google puts it in the sign-in
  /// token, and the backend checks it (GOOGLE_CLIENT_IDS). Not a secret.
  static const googleWebClientId =
      '422181597028-41cre8gjugn6h8b5hcm3ms74brvhdm7o.apps.googleusercontent.com';

  /// `--dart-define=DEV_LOGIN=true` shows an email-only sign-in for a local
  /// backend with ALLOW_DEV_LOGIN=true. Never in a release build.
  static const devLogin = !kReleaseMode && bool.fromEnvironment('DEV_LOGIN');
}
