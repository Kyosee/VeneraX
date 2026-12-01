import 'dart:io';

/// Short fixed ports tried in order before an OS-assigned one, so the address
/// stays easy to type into a phone or PC browser.
const List<int> kTvLanPreferredPorts = [9988, 9989, 18765, 18766];

/// A discovered private IPv4 network interface suitable for LAN hosting.
class TvNetworkInterface {
  const TvNetworkInterface({
    required this.name,
    required this.address,
    required this.priority,
    required this.isVirtual,
  });

  final String name;
  final InternetAddress address;
  final int priority;
  final bool isVirtual;

  String get displayLabel => '$name · ${address.address}';

  @override
  bool operator ==(Object other) =>
      other is TvNetworkInterface &&
      other.address.address == address.address &&
      other.name == name;

  @override
  int get hashCode => Object.hash(name, address.address);
}

/// Returns true when [ip] is an RFC1918 private IPv4 address.
bool isPrivateLanIPv4(InternetAddress ip) {
  if (ip.type != InternetAddressType.IPv4) return false;
  final b = ip.rawAddress;
  if (b.length != 4) return false;
  return b[0] == 10 ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31);
}

bool _isLikelyVirtualInterface(String rawName) {
  final name = rawName.toLowerCase();
  const patterns = [
    'tun',
    'utun',
    'tap',
    'wg',
    'tailscale',
    'zerotier',
    'docker',
    'veth',
    'virbr',
    'vmnet',
    'vbox',
    'br-',
    'rmnet',
    'ccmni',
    'p2p',
    'dummy',
    'lo',
    'ap0',
    'swlan',
  ];
  return patterns.any(name.contains);
}

int _interfacePriority(String rawName, InternetAddress address) {
  final name = rawName.toLowerCase();
  var score = 0;
  if (_isLikelyVirtualInterface(name)) {
    score -= 100;
  } else if (name.startsWith('eth') ||
      name.startsWith('en') ||
      name.contains('ethernet')) {
    score += 120;
  } else if (name.startsWith('wlan') ||
      name.startsWith('wl') ||
      name.contains('wifi') ||
      name.contains('wi-fi')) {
    score += 110;
  } else {
    score += 40;
  }

  final b = address.rawAddress;
  if (b[0] == 192 && b[1] == 168) {
    score += 30;
  } else if (b[0] == 10) {
    score += 20;
  } else if (b[0] == 172) {
    score += 10;
  }
  return score;
}

/// Discovers LAN IPv4 addresses on this TV, ordered by likelihood of being the
/// home router interface (Ethernet / Wi-Fi first, VPN / virtual last).
Future<List<TvNetworkInterface>> discoverLanInterfaces() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLinkLocal: false,
    includeLoopback: false,
  );
  final seen = <String>{};
  final results = <TvNetworkInterface>[];
  for (final iface in interfaces) {
    for (final addr in iface.addresses) {
      if (!isPrivateLanIPv4(addr)) continue;
      if (!seen.add(addr.address)) continue;
      results.add(
        TvNetworkInterface(
          name: iface.name,
          address: addr,
          priority: _interfacePriority(iface.name, addr),
          isVirtual: _isLikelyVirtualInterface(iface.name),
        ),
      );
    }
  }
  results.sort((a, b) {
    final byPriority = b.priority.compareTo(a.priority);
    if (byPriority != 0) return byPriority;
    return a.address.address.compareTo(b.address.address);
  });
  return results;
}

/// Binds an [HttpServer] on [address], preferring friendly ports in
/// [preferredPorts] before falling back to port 0.
Future<HttpServer> bindTvLanHttpServer(
  InternetAddress address, {
  List<int> preferredPorts = kTvLanPreferredPorts,
}) async {
  for (final port in preferredPorts) {
    try {
      return await HttpServer.bind(address, port);
    } on SocketException {
      continue;
    }
  }
  return HttpServer.bind(address, 0);
}
