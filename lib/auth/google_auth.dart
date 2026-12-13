import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:googleapis_auth/auth_io.dart' as gauth;
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import 'oauth_flow.dart';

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

  /// Whether this build carries its own client (from CI secrets).
  bool get hasBuiltInClient => false;

  /// Whether a client entered in Settings is overriding the built-in one.
  bool get usingOwnClient => false;

  /// Saves the OAuth client entered in Settings. Signs out if it changed.
  Future<void> setClient(OAuthClient? client) async {}

  /// True while a browser sign-in has started and not finished. Settings then
  /// offers to finish it by pasting the address the browser ended on.
  bool get signInPending => false;

  /// Finishes a pending sign-in from the address the browser ended on.
  Future<void> finishSignIn(String browserAddress) async {}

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

  static const _credsKey = '${AppConfig.storagePrefix}google_credentials';
  static const _idKey = '${AppConfig.storagePrefix}google_client_id';
  static const _secretKey = '${AppConfig.storagePrefix}google_client_secret';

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
  @override
  bool get hasBuiltInClient => AppConfig.googleDesktopClientId.isNotEmpty;
  @override
  bool get usingOwnClient => _client != null;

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
    final before = _effective;
    if (client == null) {
      await _store.delete(key: _idKey);
      await _store.delete(key: _secretKey);
    } else {
      await _store.write(key: _idKey, value: client.id);
      await _store.write(key: _secretKey, value: client.secret);
    }
    _client = client;
    final after = _effective;
    if (before?.id != after?.id || before?.secret != after?.secret) {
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
      final pend = await _store.read(key: _pendingKey);
      if (pend != null) {
        final p = PendingSignIn.fromJson(jsonDecode(pend) as Map<String, dynamic>);
        if (p.expired) {
          await _store.delete(key: _pendingKey);
        } else {
          _pending = p;
        }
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

  static const _pendingKey = '${AppConfig.storagePrefix}google_pending_sign_in';
  PendingSignIn? _pending;
  Completer<String>? _waiting;

  @override
  bool get signInPending => _pending != null && !_pending!.expired;

  Future<void> _setPending(PendingSignIn? p) async {
    _pending = p;
    if (p == null) {
      await _store.delete(key: _pendingKey);
    } else {
      await _store.write(key: _pendingKey, value: jsonEncode(p.toJson()));
    }
    notifyListeners();
  }

  OAuthClient get _oauth {
    _clientId; // throws AuthConfigError when missing
    return _effective!;
  }

  /// Browser sign-in. The app listens on 127.0.0.1 for Google's redirect.
  /// If Android stops the app meanwhile, the browser shows "can't be
  /// reached"; the user copies that address and pastes it in Settings, which
  /// calls [finishSignIn] with the details saved here.
  @override
  Future<void> signIn() async {
    final client = _oauth;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final pending = PendingSignIn.start(server.port);
    await _setPending(pending);
    final waiting = _waiting = Completer<String>();
    server.listen((req) async {
      final q = req.uri.queryParameters;
      if (!q.containsKey('code') && !q.containsKey('error')) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      try {
        final code = parseRedirect(req.uri.toString(), pending);
        req.response.headers.contentType = ContentType.html;
        req.response.write(signedInPage);
        if (!waiting.isCompleted) waiting.complete(code);
      } on Object catch (e) {
        req.response.write('Sign-in failed: $e');
        if (!waiting.isCompleted) waiting.completeError(e);
      }
      await req.response.close();
    });
    try {
      await launchUrl(authUrl(client, pending, AppConfig.sheetsScopes),
          mode: LaunchMode.externalApplication);
      final code = await waiting.future.timeout(const Duration(minutes: 15));
      // Android blocks network for apps in the background, and the browser
      // is still in front at this point. Wait until the user is back.
      await _waitForForeground();
      await _exchange(client, pending, code);
    } finally {
      _waiting = null;
      await server.close(force: true);
    }
  }

  @override
  Future<void> finishSignIn(String browserAddress) async {
    final p = _pending;
    if (p == null || p.expired) {
      await _setPending(null);
      throw OAuthFlowError('That sign-in has expired. Tap Sign in with Google again.');
    }
    final code = parseRedirect(browserAddress, p);
    final w = _waiting;
    if (w != null && !w.isCompleted) {
      w.complete(code); // signIn() is still waiting and does the exchange
      return;
    }
    await _exchange(_oauth, p, code);
  }

  Future<void> _waitForForeground() async {
    final WidgetsBinding b;
    try {
      b = WidgetsBinding.instance;
    } on Object {
      return; // no Flutter binding (tests)
    }
    final state = b.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) return;
    final back = Completer<void>();
    final listener = AppLifecycleListener(onResume: () {
      if (!back.isCompleted) back.complete();
    });
    try {
      await back.future.timeout(const Duration(minutes: 10));
    } finally {
      listener.dispose();
    }
  }

  Future<void> _exchange(OAuthClient client, PendingSignIn p, String code) async {
    final base = http.Client();
    try {
      for (var attempt = 1;; attempt++) {
        try {
          final creds = await exchangeCode(base, client, p, code, AppConfig.sheetsScopes);
          await _save(creds);
          break;
        } on Exception catch (e) {
          final network = e is SocketException || e is http.ClientException;
          if (!network) rethrow;
          if (attempt >= 3) {
            throw OAuthFlowError(
                "Couldn't reach Google from the app. Check the connection, then use Finish sign-in and paste the browser's address again.");
          }
          await Future<void>.delayed(Duration(seconds: 2 * attempt));
        }
      }
    } finally {
      base.close();
    }
    await _setPending(null);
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
