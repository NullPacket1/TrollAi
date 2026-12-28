/// Validates and canonicalizes a provider base URL.
///
/// Scheme and host are normalized because they are case-insensitive. The path
/// remains case-sensitive because HTTP servers may treat `/v1` and `/V1` as
/// different endpoints. Trailing slashes are removed to avoid false changes.
Uri parseProviderBaseUri(String raw) {
  final value = raw.trim().replaceAll(RegExp(r'/+$'), '');
  final parsed = Uri.tryParse(value);
  if (parsed == null ||
      parsed.scheme.toLowerCase() != 'https' ||
      parsed.host.isEmpty ||
      parsed.userInfo.isNotEmpty ||
      parsed.hasQuery ||
      parsed.hasFragment ||
      parsed.host.contains(' ')) {
    throw ArgumentError(
      'Base URL must be a valid HTTPS URL without credentials, query, or fragment.',
    );
  }
  return parsed.replace(
    scheme: parsed.scheme.toLowerCase(),
    host: parsed.host.toLowerCase(),
    path: parsed.path.replaceFirst(RegExp(r'/+$'), ''),
  );
}

String providerEndpointIdentity(String raw) => parseProviderBaseUri(raw).toString();
