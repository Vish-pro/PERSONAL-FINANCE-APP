import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:googleapis_auth/auth_io.dart' as gauth;
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';

/// Thrown when sign-in can't start because no OAuth client is set up yet;
/// the message says what to do.
class AuthConfigError implements Exception {
  AuthConfigError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// An OAuth "Desktop app" client, as entered in Settings or built in.
class OAuthClient {
  const OAuthClient(this.id, this.secret);
  final String id;
  final String secret;

  /// Accepts the client ID on its own, or the whole JSON file that Google
  /// Cloud lets you download for the client (`{"installed": {...}}`).
  static OAuthClient? parse(String idOrJson, String secret) {
    final text = idOrJson.trim();
    if (text.startsWith('{')) {
      try {
        final map = jsonDecode(text) as Map<String, dynamic>;
        final inner = (map['installed'] ?? map['web'] ?? map) as Map<String, dynamic>;
        final id = (inner['client_id'] as String?)?.trim() ?? '';
        final s = (inner['client_secret'] as String?)?.trim() ?? secret.trim();
        return id.isEmpty ? null : OAuthClient(id, s);
      } on Object {
        return null;
      }
    }
    return text.isEmpty ? null : OAuthClient(text, secret.trim());
  }
}

/// Gives the sync service an HTTP client authorised for the Sheets API.
abstract class GoogleAuth extends ChangeNotifier {
  factory GoogleAuth() => _BrowserAuth();

  /// For subclasses, including test fakes.
  GoogleAuth.base();

  bool get signedIn;
  String? get label;

  /// Whether an OAuth client is available (entered in Settings or built in).
  bool get hasClient => false;

  /// Client ID shown in Settings, or null when none is set.
  String? get clientId => null;

  /// Saves the OAuth client entered in Settings. Signs out if it changed.
  Future<void> setClient(OAuthClient? client) async {}

  /// Restores a previous sign-in without showing any UI.
  Future<void> restore();

  /// Interactive sign-in. Must be called from a user action.
  Future<void> signIn();

  Future<void> signOut();

  /// Returns null when the user isn't signed in. With [interactive] it may
  /// show the consent screen again if the token was revoked.
  Future<http.Client?> client({bool interactive = false});
}

/// OAuth "Desktop app" loopback flow, used on Android and Windows: opens the
/// browser, listens on 127.0.0.1 for the redirect, then keeps the refresh
/// token in the OS credential store via flutter_secure_storage. One Desktop
/// client works on every device, and it doesn't depend on the APK's signing
/// key, so there is no SHA-1 to register.
class _BrowserAuth extends GoogleAuth {
  _BrowserAuth() : super.base();

  static const _credsKey = 'google_credentials';
  static const _idKey = 'google_client_id';
  static const _secretKey = 'google_client_secret';

  final FlutterSecureStorage _store = const FlutterSecureStorage();
  gauth.AccessCredentials? _creds;
  OAuthClient? _client;
  StreamSubscription<gauth.AccessCredentials>? _updates;

  @override
  bool get signedIn => _creds?.refreshToken != null;
  @override
  String? get label => signedIn ? 'Google account connected' : null;

  OAuthClient? get _effective =>
      _client ??
      (AppConfig.googleDesktopClientId.isEmpty
          ? null
          : const OAuthClient(
              AppConfig.googleDesktopClientId, AppConfig.googleDesktopClientSecret));

  @override
  bool get hasClient => _effective != null;
  @override
  String? get clientId => _effective?.id;

  gauth.ClientId get _clientId {
    final c = _effective;
    if (c == null) {
      throw AuthConfigError(
          'Add your Google OAuth client first: Settings, then "Google sign-in client". The README explains how to get one.');
    }
    return gauth.ClientId(c.id, c.secret.isEmpty ? null : c.secret);
  }

  @override
  Future<void> setClient(OAuthClient? client) async {
    final changed = client?.id != _client?.id || client?.secret != _client?.secret;
    if (client == null) {
      await _store.delete(key: _idKey);
      await _store.delete(key: _secretKey);
    } else {
      await _store.write(key: _idKey, value: client.id);
      await _store.write(key: _secretKey, value: client.secret);
    }
    _client = client;
    if (changed) {
      await signOut();
    } else {
      notifyListeners();
    }
  }

  @override
  Future<void> restore() async {
    try {
      final id = await _store.read(key: _idKey);
      if (id != null && id.isNotEmpty) {
        _client = OAuthClient(id, await _store.read(key: _secretKey) ?? '');
      }
      final raw = await _store.read(key: _credsKey);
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
    await _store.write(key: _credsKey, value: jsonEncode(c.toJson()));
  }

  @override
  Future<void> signIn() async {
    final id = _clientId;
    final base = http.Client();
    try {
      final creds = await gauth.obtainAccessCredentialsViaUserConsent(
        id,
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
    await _store.delete(key: _credsKey);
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
