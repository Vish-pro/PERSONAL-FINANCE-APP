import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis_auth/auth_io.dart' as gauth;
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';

/// Thrown when a sign-in can't proceed because a build-time OAuth setting is
/// missing; the message says which one.
class AuthConfigError implements Exception {
  AuthConfigError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Gives the sync service an HTTP client authorised for the Sheets API.
abstract class GoogleAuth extends ChangeNotifier {
  factory GoogleAuth() =>
      Platform.isAndroid ? _AndroidAuth() : _DesktopAuth();
  /// For subclasses, including test fakes.
  GoogleAuth.base();

  bool get signedIn;
  String? get label;

  /// Restores a previous sign-in without showing any UI.
  Future<void> restore();

  /// Interactive sign-in. Must be called from a user action.
  Future<void> signIn();

  Future<void> signOut();

  /// Returns null when the user isn't signed in. With [interactive] it may
  /// show the consent screen again if the token was revoked.
  Future<http.Client?> client({bool interactive = false});
}

// ---------------------------------------------------------------- Android --

class _AndroidAuth extends GoogleAuth {
  _AndroidAuth() : super.base();

  final GoogleSignIn _gsi = GoogleSignIn.instance;
  bool _initialised = false;
  GoogleSignInAccount? _account;

  @override
  bool get signedIn => _account != null;
  @override
  String? get label => _account?.email;

  Future<void> _init() async {
    if (_initialised) return;
    if (AppConfig.googleWebClientId.isEmpty) {
      throw AuthConfigError(
          'This build has no GOOGLE_WEB_CLIENT_ID. See the README, section "Google sign-in".');
    }
    await _gsi.initialize(serverClientId: AppConfig.googleWebClientId);
    _initialised = true;
  }

  @override
  Future<void> restore() async {
    try {
      await _init();
      _account = await _gsi.attemptLightweightAuthentication();
    } on Object catch (e) {
      debugPrint('Silent sign-in failed: $e');
      _account = null;
    }
    notifyListeners();
  }

  @override
  Future<void> signIn() async {
    await _init();
    _account = await _gsi.authenticate(scopeHint: AppConfig.sheetsScopes);
    await _account!.authorizationClient.authorizeScopes(AppConfig.sheetsScopes);
    notifyListeners();
  }

  @override
  Future<void> signOut() async {
    if (_initialised) await _gsi.disconnect();
    _account = null;
    notifyListeners();
  }

  @override
  Future<http.Client?> client({bool interactive = false}) async {
    final account = _account;
    if (account == null) return null;
    final headers = await account.authorizationClient.authorizationHeaders(
      AppConfig.sheetsScopes,
      promptIfNecessary: interactive,
    );
    if (headers == null) return null;
    return _HeaderClient(headers);
  }
}

class _HeaderClient extends http.BaseClient {
  _HeaderClient(this._headers);
  final Map<String, String> _headers;
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

// ---------------------------------------------------------------- Windows --

/// OAuth "Desktop app" loopback flow: opens the browser, listens on
/// localhost for the redirect, then keeps the refresh token in the OS
/// credential store (Windows Credential Manager via flutter_secure_storage).
class _DesktopAuth extends GoogleAuth {
  _DesktopAuth() : super.base();

  static const _storeKey = 'google_credentials';
  final FlutterSecureStorage _store = const FlutterSecureStorage();
  gauth.AccessCredentials? _creds;
  StreamSubscription<gauth.AccessCredentials>? _updates;

  @override
  bool get signedIn => _creds?.refreshToken != null;
  @override
  String? get label => signedIn ? 'Google account connected' : null;

  gauth.ClientId get _clientId {
    if (AppConfig.googleDesktopClientId.isEmpty) {
      throw AuthConfigError(
          'This build has no GOOGLE_DESKTOP_CLIENT_ID. See the README, section "Google sign-in".');
    }
    return gauth.ClientId(
      AppConfig.googleDesktopClientId,
      AppConfig.googleDesktopClientSecret.isEmpty
          ? null
          : AppConfig.googleDesktopClientSecret,
    );
  }

  @override
  Future<void> restore() async {
    try {
      final raw = await _store.read(key: _storeKey);
      if (raw != null) {
        _creds = gauth.AccessCredentials.fromJson(
            jsonDecode(raw) as Map<String, dynamic>);
      }
    } on Object catch (e) {
      debugPrint('Could not read stored credentials: $e');
      _creds = null;
    }
    notifyListeners();
  }

  Future<void> _save(gauth.AccessCredentials c) async {
    _creds = c;
    await _store.write(key: _storeKey, value: jsonEncode(c.toJson()));
  }

  @override
  Future<void> signIn() async {
    final base = http.Client();
    try {
      final creds = await gauth.obtainAccessCredentialsViaUserConsent(
        _clientId,
        AppConfig.sheetsScopes,
        base,
        (url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      );
      await _save(creds);
    } finally {
      base.close();
    }
    notifyListeners();
  }

  @override
  Future<void> signOut() async {
    await _updates?.cancel();
    _creds = null;
    await _store.delete(key: _storeKey);
    notifyListeners();
  }

  @override
  Future<http.Client?> client({bool interactive = false}) async {
    if (!signedIn) {
      if (!interactive) return null;
      await signIn();
    }
    final c = gauth.autoRefreshingClient(_clientId, _creds!, http.Client());
    await _updates?.cancel();
    _updates = c.credentialUpdates.listen(_save);
    return c;
  }
}
