import 'package:car_parts_scanner/auth/recovery_link_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseRecoveryInput', () {
    test('accepts a recovery code directly', () {
      final result = parseRecoveryInput('123456');

      expect(result.otp, '123456');
      expect(result.tokenHash, isNull);
      expect(result.authCode, isNull);
    });

    test('extracts a token from a direct Supabase recovery link', () {
      final result = parseRecoveryInput(
        'https://project.supabase.co/auth/v1/verify'
        '?token=reset-token&type=recovery',
      );

      expect(result.tokenHash, 'reset-token');
      expect(result.otp, isNull);
    });

    test('unwraps a Gmail q redirect before extracting the token', () {
      final recoveryLink = Uri.https(
        'project.supabase.co',
        '/auth/v1/verify',
        {
          'token': 'reset-token',
          'type': 'recovery',
          'redirect_to': 'omnidrive://login-callback/',
        },
      ).toString();
      final gmailLink = Uri.https(
        'www.google.com',
        '/url',
        {'q': recoveryLink, 'source': 'gmail', 'ust': 'gmail-tracking'},
      ).toString();

      final result = parseRecoveryInput(gmailLink);

      expect(result.tokenHash, 'reset-token');
    });

    test('unwraps a double-encoded Gmail url redirect', () {
      final recoveryLink = Uri.https(
        'project.supabase.co',
        '/auth/v1/verify',
        {'token': 'reset-token', 'type': 'recovery'},
      ).toString();
      final gmailLink = Uri.https(
        'www.google.com',
        '/url',
        {
          'url': Uri.encodeComponent(recoveryLink),
          'source': 'gmail',
          'usg': 'gmail-tracking',
        },
      ).toString();

      final result = parseRecoveryInput(gmailLink);

      expect(result.tokenHash, 'reset-token');
    });

    test('extracts a PKCE auth code from a reset link', () {
      final result = parseRecoveryInput(
        'https://localhost/auth/callback?code=exchange-code',
      );

      expect(result.authCode, 'exchange-code');
    });

    test('extracts session tokens from a recovery callback fragment', () {
      final result = parseRecoveryInput(
        'https://localhost/auth/callback'
        '#access_token=access&refresh_token=refresh&type=recovery',
      );

      expect(result.accessToken, 'access');
      expect(result.refreshToken, 'refresh');
    });

    test('rejects links without a recovery credential', () {
      expect(
        () => parseRecoveryInput('https://localhost/auth/callback?foo=bar'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
