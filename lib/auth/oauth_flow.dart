import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:googleapis_auth/auth_io.dart' as gauth;
import 'package:http/http.dart' as http;

import 'google_auth.dart' show OAuthClient;

/// Google OAuth for a "Desktop app" client, done by hand so a sign-in can be
/// finished even when the app's local listener isn't reachable (Android may
/// stop the app while the browser is in front). Everything needed to finish
/// is kept in [PendingSignIn], which is stored before the browser opens.

const _authEndpoint = 'https://accounts.google.com/o/oauth2/v2/auth';
const _tokenEndpoint = 'https://oauth2.googleapis.com/token';

class OAuthFlowError implements Exception {
  OAuthFlowError(this.message);
  final String message;
  @override
  String toString() => message;
}

String _random(int bytes) {
  final r = Random.secure();
  return base64UrlEncode(List<int>.generate(bytes, (_) => r.nextInt(256)))
      .replaceAll('=', '');
}

String pkceChallenge(String verifier) =>
    base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');

class PendingSignIn {
  PendingSignIn({
    required this.verifier,
    required this.state,
    required this.redirectUri,
    required this.startedAt,
  });

  factory PendingSignIn.start(int port) => PendingSignIn(
        verifier: _random(48),
        state: _random(16),
        redirectUri: 'http://127.0.0.1:$port',
        startedAt: DateTime.now().toUtc(),
      );

  factory PendingSignIn.fromJson(Map<String, dynamic> j) => PendingSignIn(
        verifier: j['verifier'] as String,
        state: j['state'] as String,
        redirectUri: j['redirectUri'] as String,
        startedAt: DateTime.parse(j['startedAt'] as String),
      );

  final String verifier;
  final String state;
  final String redirectUri;
  final DateTime startedAt;

  /// Google's codes last about 10 minutes; give up a little after that.
  bool get expired => DateTime.now().toUtc().difference(startedAt) > const Duration(minutes: 15);

  Map<String, dynamic> toJson() => {
        'verifier': verifier,
        'state': state,
        'redirectUri': redirectUri,
        'startedAt': startedAt.toIso8601String(),
      };
}

Uri authUrl(OAuthClient client, PendingSignIn p, List<String> scopes) =>
    Uri.parse(_authEndpoint).replace(queryParameters: {
      'client_id': client.id,
      'redirect_uri': p.redirectUri,
      'response_type': 'code',
      'scope': scopes.join(' '),
      'code_challenge': pkceChallenge(p.verifier),
      'code_challenge_method': 'S256',
      'state': p.state,
      'access_type': 'offline',
      'prompt': 'consent',
    });

/// Pulls the code out of the address the browser ended on. Accepts the whole
/// link, or just the part from `?` or `code=`.
String parseRedirect(String text, PendingSignIn p) {
  var t = text.trim();
  if (t.isEmpty) throw OAuthFlowError('Paste the whole address from the browser.');
  if (!t.contains('://')) {
    final q = t.indexOf('?');
    t = 'http://127.0.0.1/?${q >= 0 ? t.substring(q + 1) : t}';
  }
  final Uri uri;
  try {
    uri = Uri.parse(t);
  } on FormatException {
    throw OAuthFlowError("That doesn't look like the browser's address.");
  }
  final q = uri.queryParameters;
  final err = q['error'];
  if (err != null) {
    throw OAuthFlowError(err == 'access_denied'
        ? 'Google sign-in was cancelled.'
        : 'Google returned an error: $err');
  }
  final code = q['code'];
  if (code == null || code.isEmpty) {
    throw OAuthFlowError('No sign-in code in that address. Copy it from the page Google opened after you allowed access.');
  }
  if (q['state'] != p.state) {
    throw OAuthFlowError('That address is from a different sign-in. Start sign-in again.');
  }
  return code;
}

Future<gauth.AccessCredentials> exchangeCode(
  http.Client http,
  OAuthClient client,
  PendingSignIn p,
  String code,
  List<String> scopes,
) async {
  final res = await http.post(Uri.parse(_tokenEndpoint), body: {
    'code': code,
    'client_id': client.id,
    if (client.secret.isNotEmpty) 'client_secret': client.secret,
    'redirect_uri': p.redirectUri,
    'grant_type': 'authorization_code',
    'code_verifier': p.verifier,
  });
  final body = jsonDecode(res.body) as Map<String, dynamic>;
  if (res.statusCode != 200) {
    final e = body['error_description'] ?? body['error'] ?? res.statusCode;
    throw OAuthFlowError('Google didn\'t accept the sign-in: $e');
  }
  final refresh = body['refresh_token'] as String?;
  if (refresh == null) {
    throw OAuthFlowError('Google gave no refresh token. Remove the app\'s access in your Google account and sign in again.');
  }
  final expiresIn = (body['expires_in'] as num?)?.toInt() ?? 3600;
  return gauth.AccessCredentials(
    gauth.AccessToken(
      'Bearer',
      body['access_token'] as String,
      DateTime.now().toUtc().add(Duration(seconds: expiresIn - 30)),
    ),
    refresh,
    ((body['scope'] as String?) ?? scopes.join(' ')).split(' '),
  );
}

/// Shown in the browser after Google redirects back. The button uses
/// Chrome's intent link to bring the app to the front.
const signedInPage = '''<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Signed in</title><body style="font-family:sans-serif;padding:32px;text-align:center">
<h2>Almost done</h2><p>Go back to the Money app to finish signing in.</p>
<p><a href="intent:#Intent;action=android.intent.action.MAIN;category=android.intent.category.LAUNCHER;package=space.vishwa.finance_app;end"
style="display:inline-block;padding:12px 24px;border-radius:24px;background:#3F6CDF;color:#fff;text-decoration:none">Open Money</a></p></body>''';
