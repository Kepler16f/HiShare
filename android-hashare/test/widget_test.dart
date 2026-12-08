import 'package:flutter_test/flutter_test.dart';
import 'package:hashare/core/models.dart';

void main() {
  test('formatBytes formats human-readable sizes', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(2048), '2.0 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
  });

  test('PeerDevice parses HiShare computer and Huawei phone kinds', () {
    final pc = PeerDevice.fromJson({
      'id': 'AABBCC',
      'short_id': 'AABBCC',
      'name': 'Windows PC',
      'host': '192.168.1.10',
      'port': 5684,
      'kind': 'computer',
      'online': true,
      'accepts': true,
      'seen_secs_ago': 1,
    });
    expect(pc.kindLabel, 'HiShare / 电脑端');
    expect(pc.online, isTrue);

    final phone = PeerDevice.fromJson({
      'id': 'DDEEFF',
      'short_id': 'DDEEFF',
      'name': 'Mate 70',
      'host': '192.168.1.20',
      'port': 38400,
      'kind': 'phone',
      'online': true,
      'accepts': true,
      'seen_secs_ago': 2,
    });
    expect(phone.kindLabel, '鸿蒙手机');
  });
}
