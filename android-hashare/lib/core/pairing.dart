import 'dart:io';

// QR payloads contain no private key and grant no permissions by themselves.
class PairCard {
  final String name, host, id, key;
  final int port;
  const PairCard(this.name, this.host, this.port, this.id, this.key);

  static bool lan(String value) {
    final address = InternetAddress.tryParse(value);
    if (address == null ||
        address.type != InternetAddressType.IPv4 ||
        address.address != value) {
      return false;
    }
    final b = address.rawAddress;
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 100 && b[1] >= 64 && b[1] < 128);
  }

  String encode() => Uri(
    scheme: 'hashare',
    host: 'pair',
    path: '/1',
    queryParameters: {
      'name': name,
      'ip': host,
      'port': port.toString(),
      'id': id,
      'key': key,
    },
  ).toString();

  String get code => key
      .substring(0, 16)
      .toUpperCase()
      .replaceAllMapped(RegExp('.{4}'), (m) => '${m[0]} ')
      .trim();

  static PairCard? parse(String input) {
    if (input.length > 1500) return null;
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        uri.scheme != 'hashare' ||
        uri.host != 'pair' ||
        uri.path != '/1' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasFragment) {
      return null;
    }
    final q = uri.queryParameters;
    final name = q['name'] ?? '',
        host = q['ip'] ?? '',
        id = q['id'] ?? '',
        key = q['key'] ?? '';
    final port = int.tryParse(q['port'] ?? '') ?? 0;
    if (!lan(host) ||
        port < 1024 ||
        port > 65535 ||
        name.trim().isEmpty ||
        name.length > 96 ||
        RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]').hasMatch(name) ||
        !RegExp(r'^[a-fA-F0-9]{12}$').hasMatch(id) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(key)) {
      return null;
    }
    return PairCard(name, host, port, id, key);
  }
}
