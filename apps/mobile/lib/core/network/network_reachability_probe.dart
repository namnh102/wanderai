import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Probes whether the device currently has general internet connectivity so
/// callers (such as [LoginScreen] / `AuthNotifier`) can accurately distinguish:
/// 1. Device has NO network (`Wi-Fi` / `4G` off) -> "Không có kết nối mạng."
/// 2. Device HAS internet, but backend domain failed DNS / refused connection ->
///    "Không thể kết nối tới máy chủ. Vui lòng thử lại sau."
abstract class NetworkReachabilityProbe {
  Future<bool> hasInternetAccess();
}

class FixedNetworkReachabilityProbe implements NetworkReachabilityProbe {
  final bool isOnline;

  const FixedNetworkReachabilityProbe(this.isOnline);

  @override
  Future<bool> hasInternetAccess() async => isOnline;
}

class DefaultNetworkReachabilityProbe implements NetworkReachabilityProbe {
  final bool allowInFlutterTest;
  final List<(String host, int port)> tcpTargets;
  final List<String> dnsCanaryHosts;
  final Duration timeout;

  const DefaultNetworkReachabilityProbe({
    this.allowInFlutterTest = false,
    this.tcpTargets = const [
      ('1.1.1.1', 53),
      ('8.8.8.8', 53),
    ],
    this.dnsCanaryHosts = const ['cloudflare.com', 'google.com'],
    this.timeout = const Duration(milliseconds: 1200),
  });

  @override
  Future<bool> hasInternetAccess() async {
    if (!allowInFlutterTest &&
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return false;
    }

    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.any,
      );
      final hasNonLinkLocalAddress = interfaces.any(
        (iface) => iface.addresses.any((addr) => !addr.isLinkLocal),
      );
      if (!hasNonLinkLocalAddress && tcpTargets.every((t) => t.$1 != '127.0.0.1')) {
        return false;
      }
    } catch (_) {
      // Proceed to active socket/DNS canary checks if interface enumeration is restricted.
    }

    final completer = Completer<bool>();
    var remaining = tcpTargets.length + dnsCanaryHosts.length;
    if (remaining == 0) {
      return false;
    }

    void markSuccess() {
      if (!completer.isCompleted) {
        completer.complete(true);
      }
    }

    void markFailure() {
      remaining--;
      if (remaining <= 0 && !completer.isCompleted) {
        completer.complete(false);
      }
    }

    for (final (host, port) in tcpTargets) {
      Socket.connect(host, port, timeout: timeout).then((socket) {
        socket.destroy();
        markSuccess();
      }).catchError((_) {
        markFailure();
      });
    }

    for (final host in dnsCanaryHosts) {
      InternetAddress.lookup(host).timeout(timeout).then((addrs) {
        if (addrs.any((a) => a.rawAddress.isNotEmpty)) {
          markSuccess();
        } else {
          markFailure();
        }
      }).catchError((_) {
        markFailure();
      });
    }

    return completer.future.timeout(timeout, onTimeout: () => false);
  }
}

final networkReachabilityProbeProvider = Provider<NetworkReachabilityProbe>(
  (ref) => const DefaultNetworkReachabilityProbe(),
);
