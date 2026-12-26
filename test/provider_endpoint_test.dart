import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/services/provider_endpoint.dart';

void main() {
  test('normalizes scheme, host casing, and trailing slash', () {
    expect(
      providerEndpointIdentity('HTTPS://API.EXAMPLE/v1/'),
      'https://api.example/v1',
    );
  });

  test('keeps API path casing significant', () {
    expect(
      providerEndpointIdentity('https://api.example/v1'),
      isNot(providerEndpointIdentity('https://api.example/V1')),
    );
  });

  test('rejects insecure, credential-bearing, query, and fragment URLs', () {
    for (final value in [
      'http://api.example/v1',
      'https://user:pass@api.example/v1',
      'https://api.example/v1?key=secret',
      'https://api.example/v1#fragment',
      'not a URL',
    ]) {
      expect(
        () => parseProviderBaseUri(value),
        throwsA(isA<ArgumentError>()),
        reason: 'Rejected endpoint: $value',
      );
    }
  });
}
