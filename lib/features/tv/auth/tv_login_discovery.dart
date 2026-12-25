import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;

import '../../../core/diagnostics/device_log.dart';

/// Test override for [supportsLanBroadcastDiscovery].
@visibleForTesting
bool? debugLanBroadcastDiscoveryOverride;

/// Whether UDP broadcast discovery (`255.255.255.255`) is supported on this
/// platform. iOS requires Apple's restricted multicast entitlement for UDP
/// broadcast, so iOS uses QR code scanning and manual `IP:port` entry instead.
bool get supportsLanBroadcastDiscovery {
  final override = debugLanBroadcastDiscoveryOverride;
  if (override != null) return override;
  return !kIsWeb && defaultTargetPlatform != TargetPlatform.iOS;
}

/// UDP port used for LAN discovery of Kotone TV pairing sessions.
const int kTvLoginDiscoveryPort = 45762;

/// Maximum accepted UDP datagram payload size in bytes.
const int kTvLoginDiscoveryMaxPacketBytes = 512;

const String _kDiscoverMessageType = 'kotone_tv_login_discover';
const String _kOfferMessageType = 'kotone_tv_login_offer';
const int _kDiscoveryProtocolVersion = 1;

final RegExp _sessionIdPattern = RegExp(r'^[A-Za-z0-9_-]{16,64}$');

/// Returns true if [address] is a private LAN IPv4 address (RFC 1918 or
/// link-local `169.254/16`) or loopback (`127/8` when [allowLoopback] is true).
bool isAllowedPrivateIpv4(
  InternetAddress address, {
  bool allowLoopback = true,
}) {
  if (address.type != InternetAddressType.IPv4) return false;
  final raw = address.rawAddress;
  if (raw.length != 4) return false;
  final a = raw[0];
  final b = raw[1];
  if (allowLoopback && a == 127) return true;
  if (a == 10) return true;
  if (a == 172 && b >= 16 && b <= 31) return true;
  if (a == 192 && b == 168) return true;
  if (a == 169 && b == 254) return true;
  return false;
}

/// Parses an IPv4 string and verifies it is a private LAN (or optional
/// loopback) address. Returns null otherwise.
InternetAddress? tryParseAllowedPrivateIpv4(
  String host, {
  bool allowLoopback = true,
}) {
  final addr = InternetAddress.tryParse(host.trim());
  if (addr == null) return null;
  return isAllowedPrivateIpv4(addr, allowLoopback: allowLoopback) ? addr : null;
}

/// Discovered TV pairing session on the local network.
class DiscoveredTvLoginDevice {
  const DiscoveredTvLoginDevice({
    required this.host,
    required this.port,
    required this.deviceName,
    required this.sessionId,
  });

  final String host;
  final int port;
  final String deviceName;
  final String sessionId;

  String get addressLabel => '$host:$port';
}

/// Rate limiter for UDP discovery responses on the TV side:
/// - At least [perIpInterval] between responses to the same IP (capped at
///   [maxTrackedIps] entries, evicting oldest).
/// - At most [maxGlobalResponsesPerSecond] total responses per 1-second window.
class DiscoveryRateLimiter {
  DiscoveryRateLimiter({
    DateTime Function()? now,
    this.perIpInterval = const Duration(seconds: 1),
    this.maxTrackedIps = 64,
    this.maxGlobalResponsesPerSecond = 10,
  }) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Duration perIpInterval;
  final int maxTrackedIps;
  final int maxGlobalResponsesPerSecond;

  final LinkedHashMap<String, DateTime> _lastByIp = LinkedHashMap();
  final Queue<DateTime> _recentGlobal = Queue();

  bool allow(String ip) {
    final current = _now();
    final cutoff = current.subtract(const Duration(seconds: 1));
    while (_recentGlobal.isNotEmpty && _recentGlobal.first.isBefore(cutoff)) {
      _recentGlobal.removeFirst();
    }
    if (_recentGlobal.length >= maxGlobalResponsesPerSecond) {
      return false;
    }

    final previous = _lastByIp[ip];
    if (previous != null && current.difference(previous) < perIpInterval) {
      return false;
    }

    _lastByIp.remove(ip);
    _lastByIp[ip] = current;
    while (_lastByIp.length > maxTrackedIps) {
      _lastByIp.remove(_lastByIp.keys.first);
    }
    _recentGlobal.addLast(current);
    return true;
  }
}

/// TV-side UDP responder advertising an active local pairing session.
class TvLoginDiscoveryResponder {
  TvLoginDiscoveryResponder({
    required this.httpPort,
    required this.deviceName,
    required this.sessionId,
    this.port = kTvLoginDiscoveryPort,
    DiscoveryRateLimiter? rateLimiter,
  }) : _rateLimiter = rateLimiter ?? DiscoveryRateLimiter();

  final int httpPort;
  final String deviceName;
  final String sessionId;
  final int port;
  final DiscoveryRateLimiter _rateLimiter;

  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _sub;

  int get boundPort => _socket?.port ?? port;

  Future<bool> start() async {
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
      );
      _socket = socket;
      _sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        _handleDatagram(socket, datagram);
      });
      DeviceLog.write('tv-login', 'discovery_started');
      return true;
    } catch (_) {
      // Port conflict or platform restriction: fallback to QR / manual entry.
      DeviceLog.write('tv-login', 'discovery_unavailable');
      return false;
    }
  }

  void _handleDatagram(RawDatagramSocket socket, Datagram datagram) {
    if (datagram.data.isEmpty ||
        datagram.data.length > kTvLoginDiscoveryMaxPacketBytes) {
      return;
    }
    if (!isAllowedPrivateIpv4(datagram.address, allowLoopback: true)) {
      return;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(datagram.data));
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    if (decoded['type'] != _kDiscoverMessageType ||
        decoded['v'] != _kDiscoveryProtocolVersion) {
      return;
    }
    if (!_rateLimiter.allow(datagram.address.address)) {
      return;
    }
    final safeName = deviceName.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
    final trimmedName = safeName.length > 48
        ? safeName.substring(0, 48)
        : safeName;
    final payload = utf8.encode(
      jsonEncode(<String, Object>{
        'type': _kOfferMessageType,
        'v': _kDiscoveryProtocolVersion,
        'port': httpPort,
        'name': trimmedName.isEmpty ? 'Google TV' : trimmedName,
        'sessionId': sessionId,
      }),
    );
    try {
      socket.send(payload, datagram.address, datagram.port);
    } catch (_) {}
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _socket?.close();
    _socket = null;
  }
}

/// Phone-side UDP scanner that discovers active TV pairing sessions on the LAN.
class TvLoginDiscoveryScanner {
  const TvLoginDiscoveryScanner();

  Future<List<DiscoveredTvLoginDevice>> scan({
    Duration timeout = const Duration(seconds: 2),
    int targetPort = kTvLoginDiscoveryPort,
    List<InternetAddress>? targets,
  }) async {
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      final found = <String, DiscoveredTvLoginDevice>{};
      final sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket!.receive();
        if (datagram == null) return;
        final parsed = tryParseOfferDatagram(datagram);
        if (parsed != null) {
          found['${parsed.host}:${parsed.port}:${parsed.sessionId}'] = parsed;
        }
      });

      final probe = utf8.encode(
        jsonEncode(<String, Object>{
          'type': _kDiscoverMessageType,
          'v': _kDiscoveryProtocolVersion,
        }),
      );
      final destinations =
          targets ?? <InternetAddress>[InternetAddress('255.255.255.255')];
      for (final dst in destinations) {
        try {
          socket.send(probe, dst, targetPort);
        } catch (_) {}
      }

      await Future<void>.delayed(timeout);
      await sub.cancel();
      return found.values.toList(growable: false);
    } catch (_) {
      return const <DiscoveredTvLoginDevice>[];
    } finally {
      socket?.close();
    }
  }

  /// Parses and validates a single UDP offer datagram. Returns null if invalid.
  static DiscoveredTvLoginDevice? tryParseOfferDatagram(Datagram datagram) {
    if (datagram.data.isEmpty ||
        datagram.data.length > kTvLoginDiscoveryMaxPacketBytes) {
      return null;
    }
    if (!isAllowedPrivateIpv4(datagram.address, allowLoopback: true)) {
      return null;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(datagram.data));
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    if (decoded['type'] != _kOfferMessageType ||
        decoded['v'] != _kDiscoveryProtocolVersion) {
      return null;
    }
    final port = decoded['port'];
    final name = decoded['name'];
    final sessionId = decoded['sessionId'];
    if (port is! int || port < 1 || port > 65535) return null;
    if (name is! String) return null;
    if (sessionId is! String || !_sessionIdPattern.hasMatch(sessionId)) {
      return null;
    }
    final cleanName = name.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
    final safeName = cleanName.length > 48
        ? cleanName.substring(0, 48)
        : (cleanName.isEmpty ? 'Google TV' : cleanName);
    return DiscoveredTvLoginDevice(
      host: datagram.address.address,
      port: port,
      deviceName: safeName,
      sessionId: sessionId,
    );
  }
}

/// Picks the best private IPv4 address of this device for LAN pairing QR/display.
Future<String?> resolveLocalLanIpv4() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    String? fallback;
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        if (!isAllowedPrivateIpv4(addr, allowLoopback: false)) continue;
        // Prefer standard RFC 1918 addresses over link-local.
        if (addr.rawAddress[0] == 192 ||
            addr.rawAddress[0] == 10 ||
            addr.rawAddress[0] == 172) {
          return addr.address;
        }
        fallback ??= addr.address;
      }
    }
    return fallback;
  } catch (_) {
    return null;
  }
}
