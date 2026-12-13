import 'dart:convert';

import 'package:finance_app/auth/google_auth.dart';
import 'package:finance_app/auth/oauth_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final p = PendingSignIn(
    verifier: 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk',
    state: 'made-up-state',
    redirectUri: 'http://127.0.0.1:35339',
    startedAt: DateTime.now().toUtc(),
  );
  const client = OAuthClient('123-x.apps.googleusercontent.com', 'made-up');

  test('PKCE challenge matches RFC 7636 example', () {
    expect(pkceChallenge(p.verifier), 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
  });

  test('auth URL carries redirect, PKCE and offline access', () {
    final u = authUrl(client, p, ['scope-a']);
    expect(u.queryParameters['redirect_uri'], 'http://127.0.0.1:35339');
    expect(u.queryParameters['code_challenge_method'], 'S256');
    expect(u.queryParameters['access_type'], 'offline');
    expect(u.queryParameters['state'], 'made-up-state');
  });

  test('parses the full address, a partial one, and rejects bad ones', () {
    const full = 'http://127.0.0.1:35339/?state=made-up-state&code=4/abc&scope=x';
    expect(parseRedirect(full, p), '4/abc');
    expect(parseRedirect('state=made-up-state&code=4/abc', p), '4/abc');
    expect(() => parseRedirect('http://127.0.0.1:1/?state=other&code=4/abc', p),
        throwsA(isA<OAuthFlowError>()));
    expect(() => parseRedirect('http://127.0.0.1:1/?error=access_denied&state=made-up-state', p),
        throwsA(isA<OAuthFlowError>()));
    expect(() => parseRedirect('hello', p), throwsA(isA<OAuthFlowError>()));
  });

  test('pending sign-in survives a round trip through storage', () {
    final back = PendingSignIn.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
    expect(back.state, p.state);
    expect(back.redirectUri, p.redirectUri);
    expect(back.expired, isFalse);
  });

  test('code exchange sends verifier and redirect, returns credentials', () async {
    late Map<String, String> sent;
    final mock = MockClient((req) async {
      sent = Uri.splitQueryString(req.body);
      return http.Response(
          jsonEncode({'access_token': 'at', 'refresh_token': 'rt', 'expires_in': 3599, 'scope': 'scope-a'}),
          200);
    });
    final c = await exchangeCode(mock, client, p, '4/abc', ['scope-a']);
    expect(sent['code_verifier'], p.verifier);
    expect(sent['redirect_uri'], p.redirectUri);
    expect(sent['grant_type'], 'authorization_code');
    expect(c.refreshToken, 'rt');
    expect(c.accessToken.data, 'at');
  });

  test('exchange error is readable', () async {
    final mock = MockClient((_) async =>
        http.Response(jsonEncode({'error': 'invalid_grant', 'error_description': 'Bad Request'}), 400));
    expect(() => exchangeCode(mock, client, p, 'x', ['s']), throwsA(isA<OAuthFlowError>()));
  });
}
