import 'package:finance_app/auth/google_auth.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('client ID and secret typed separately', () {
    final c = OAuthClient.parse(' 123-abc.apps.googleusercontent.com ', ' s3cret ')!;
    expect(c.id, '123-abc.apps.googleusercontent.com');
    expect(c.secret, 's3cret');
  });

  test('downloaded JSON fills both', () {
    final c = OAuthClient.parse(
        '{"installed":{"client_id":"999-x.apps.googleusercontent.com","client_secret":"made-up"}}', '')!;
    expect(c.id, '999-x.apps.googleusercontent.com');
    expect(c.secret, 'made-up');
  });

  test('empty or broken input gives null', () {
    expect(OAuthClient.parse('  ', 'x'), isNull);
    expect(OAuthClient.parse('{not json', ''), isNull);
  });
}
