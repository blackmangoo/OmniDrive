class RecoveryInput {
  final String? otp;
  final String? tokenHash;
  final String? accessToken;
  final String? refreshToken;
  final String? authCode;

  const RecoveryInput({
    this.otp,
    this.tokenHash,
    this.accessToken,
    this.refreshToken,
    this.authCode,
  });
}

RecoveryInput parseRecoveryInput(String input) {
  final value = input.trim();
  if (value.isEmpty) {
    throw const FormatException('Enter the recovery code or paste the full link.');
  }

  final looksLikeUrl =
      value.contains('://') || value.contains('?') || value.contains('#');
  if (!looksLikeUrl) return RecoveryInput(otp: value);

  final parsedUri = Uri.tryParse(value);
  if (parsedUri == null) {
    throw const FormatException('That recovery link could not be read.');
  }
  var uri = parsedUri;

  for (var depth = 0; depth < 5; depth++) {
    final nestedLink =
        uri.queryParameters['q'] ??
        uri.queryParameters['url'] ??
        uri.queryParameters['u'];
    if (nestedLink == null || nestedLink.isEmpty) break;

    final nestedUri = _parseNestedUri(nestedLink);
    if (nestedUri == null) break;
    uri = nestedUri;
  }

  final query = uri.queryParameters;
  final fragment = uri.fragment.isEmpty
      ? const <String, String>{}
      : Uri.splitQueryString(uri.fragment);
  final accessToken = fragment['access_token'] ?? query['access_token'];
  final refreshToken = fragment['refresh_token'] ?? query['refresh_token'];

  if (accessToken != null && refreshToken != null) {
    return RecoveryInput(
      accessToken: accessToken,
      refreshToken: refreshToken,
    );
  }

  final tokenHash = query['token_hash'] ?? query['token'];
  if (tokenHash != null && tokenHash.isNotEmpty) {
    return RecoveryInput(tokenHash: tokenHash);
  }

  final authCode = query['code'];
  if (authCode != null && authCode.isNotEmpty) {
    return RecoveryInput(authCode: authCode);
  }

  throw const FormatException(
    'No recovery token was found. Paste the complete reset link or its code.',
  );
}

Uri? _parseNestedUri(String value) {
  var candidate = value;
  for (var attempt = 0; attempt < 3; attempt++) {
    final uri = Uri.tryParse(candidate);
    if (uri != null && uri.hasScheme) return uri;

    try {
      final decoded = Uri.decodeComponent(candidate);
      if (decoded == candidate) break;
      candidate = decoded;
    } on FormatException {
      break;
    }
  }
  return null;
}
