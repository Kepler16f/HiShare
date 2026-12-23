import 'package:flutter_test/flutter_test.dart';
import 'package:hashare/core/app_controller.dart';
import 'package:hashare/core/hashare_ffi.dart';
import 'package:hashare/core/models.dart';

const old = '10.194.1.10', moved = '10.195.2.20';
const saved = SavedDevice(
  id: 'ABCDEF123456',
  name: '家里的手机',
  originalName: 'Phone',
  host: old,
  port: 5684,
  kind: 'phone',
  customName: true,
  savedAtMs: 1,
);

Map<String, dynamic> beacon(String id, String host, {bool online = true}) => {
  'id': id,
  'host': host,
  'name': 'Phone',
  'kind': 'phone',
  'port': 38231,
  'online': online,
  'accepts': online,
};

class RecordingFfi implements HaShareFfi {
  final calls = <(String, int, String?, String?)>[];
  int result = 0;

  @override
  int sendFiles({
    required String host,
    required int port,
    required List<String> paths,
    String? pin,
    String? recipientId,
  }) {
    calls.add((host, port, recipientId, pin));
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppController controller;
  late RecordingFfi ffi;
  setUp(() {
    ffi = RecordingFfi();
    controller = AppController(ffi: ffi)..savedDevices = [saved];
  });
  tearDown(() => controller.dispose());

  test('retry keeps recipient and pin, refreshing address and port', () async {
    ffi.result = -5;
    await controller.sendToPeer(
      host: old,
      port: saved.port,
      explicitPaths: ['pubspec.yaml'],
      fingerprint: 'pin',
      recipientId: saved.id,
    );
    final job = controller.failedSends.single;
    expect(ffi.calls.single, (old, saved.port, saved.id, 'pin'));
    controller.snapshot = EngineSnapshot.fromJson({
      'peers': [beacon('other', old), beacon(saved.id.toLowerCase(), moved)],
    });
    ffi.result = 0;
    await controller.retry(job);
    expect(ffi.calls.last, (moved, 38231, saved.id, 'pin'));
    expect(controller.failedSends, isEmpty);
  });

  test('a conflicting old address blocks sending until rediscovery', () async {
    controller.snapshot = EngineSnapshot.fromJson({
      'peers': [beacon('other', old)],
    });
    final error = await controller.sendToPeer(
      host: old,
      port: saved.port,
      explicitPaths: ['pubspec.yaml'],
      recipientId: saved.id,
    );
    expect(error, contains('目标设备已改变'));
    expect(ffi.calls, isEmpty);
    expect(controller.failedSends, hasLength(1));
  });

  test(
    'live identity wins over offline cached address and name collisions',
    () {
      controller.snapshot = EngineSnapshot.fromJson({
        'peers': [
          beacon(saved.id, old, online: false),
          beacon('other', old),
          beacon(saved.id.toLowerCase(), moved),
        ],
      });
      final live = controller.findLivePeerForSaved(saved);
      expect(live?.host, moved);
      expect(live?.port, 38231);
      expect(live?.online, isTrue);
    },
  );

  test('a recycled IP or matching display name cannot take a favorite', () {
    controller.snapshot = EngineSnapshot.fromJson({
      'peers': [beacon('other', old), beacon('third', moved)],
    });
    expect(controller.findLivePeerForSaved(saved), isNull);
    expect(controller.snapshot.peers.any(controller.isDeviceSaved), isFalse);
  });
}
