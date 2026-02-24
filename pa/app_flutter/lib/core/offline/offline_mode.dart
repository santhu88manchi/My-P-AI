import 'dart:async';
import 'dart:io';

/// Enforces offline-only behavior for app-level HTTP usage.
///
/// All outbound HTTP requests are blocked except localhost loopback, which keeps
/// local developer tooling paths viable.
class PaOfflineHttpOverrides extends HttpOverrides {
  static const Set<String> _allowedLoopbackHosts = <String>{
    'localhost',
    '127.0.0.1',
    '::1',
    '[::1]',
  };
  static const Duration _defaultHostLease = Duration(minutes: 2);
  static final Map<String, DateTime> _temporaryHostAllowList =
      <String, DateTime>{};

  static void enable() {
    _temporaryHostAllowList.clear();
    HttpOverrides.global = PaOfflineHttpOverrides();
  }

  static void clearTemporaryHostAllowListForTest() {
    _temporaryHostAllowList.clear();
  }

  static Future<T> withTemporaryHostAccess<T>(
    Uri uri,
    Future<T> Function() action, {
    Duration lease = _defaultHostLease,
  }) async {
    final host = _normalizeHost(uri.host);
    if (host.isEmpty) {
      return action();
    }
    final now = DateTime.now();
    final previousExpiry = _temporaryHostAllowList[host];
    allowHostTemporarily(host, lease: lease);
    try {
      return await action();
    } finally {
      if (previousExpiry != null && previousExpiry.isAfter(now)) {
        _temporaryHostAllowList[host] = previousExpiry;
      } else {
        _temporaryHostAllowList.remove(host);
      }
    }
  }

  static void allowHostTemporarily(
    String host, {
    Duration lease = _defaultHostLease,
  }) {
    final normalizedHost = _normalizeHost(host);
    if (normalizedHost.isEmpty ||
        _allowedLoopbackHosts.contains(normalizedHost)) {
      return;
    }
    _temporaryHostAllowList[normalizedHost] =
        DateTime.now().add(lease.isNegative ? Duration.zero : lease);
  }

  static bool isHostTemporarilyAllowedForTest(String host) {
    return _isHostAllowed(_normalizeHost(host));
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (uri) {
      final host = _normalizeHost(uri.host);
      if (_isHostAllowed(host)) {
        return 'DIRECT';
      }
      throw const SocketException(
        'Offline mode: outbound network is blocked unless user shared a URL.',
      );
    };
    return client;
  }

  static String _normalizeHost(String host) {
    return host.trim().toLowerCase();
  }

  static bool _isHostAllowed(String host) {
    if (host.isEmpty) {
      return false;
    }
    if (_allowedLoopbackHosts.contains(host)) {
      return true;
    }

    final now = DateTime.now();
    _temporaryHostAllowList.removeWhere(
      (_, expiry) => !expiry.isAfter(now),
    );
    final expiry = _temporaryHostAllowList[host];
    return expiry != null && expiry.isAfter(now);
  }
}
