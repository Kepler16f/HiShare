import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hashare/core/models.dart';
import 'package:hashare/core/native_bridge.dart';
import 'package:hashare/ui/update_dialog.dart';

void main() {
  test('shared-file import accepts Windows paths and Android batch results', () {
    final desktop = SharedFileImport.fromPlatformValue([
      r'C:\Downloads\共享文件夹',
      r'C:\Downloads\report.pdf',
    ]);
    expect(desktop.paths, hasLength(2));
    expect(desktop.paths.first, endsWith('共享文件夹'));
    expect(desktop.importing, isFalse);

    final mobile = SharedFileImport.fromPlatformValue({
      'paths': ['/cache/send_staging/report.pdf', null, ''],
      'failedCount': 1,
      'importing': true,
      'errorDetail': '设备缓存空间不足',
    });
    expect(mobile.paths, ['/cache/send_staging/report.pdf']);
    expect(mobile.failedCount, 1);
    expect(mobile.importing, isTrue);
    expect(mobile.errorDetail, '设备缓存空间不足');
  });

  test('received file action uses the exported folder URI', () {
    const uri = 'content://com.android.externalstorage.documents/document/primary%3ADownload';
    final exported = ReceiveExport.fromPlatformValue({
      'label': 'Download/report.pdf',
      'folderUri': uri,
    });

    expect(exported?.label, 'Download/report.pdf');
    expect(exported?.folderUri, uri);
    expect(ReceiveExport.fromPlatformValue(null), isNull);
    expect(ReceiveExport.fromPlatformValue({'folderUri': uri}), isNull);
  });

  testWidgets('update dialog fits a narrow window and scrolls on desktop', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var updateStarted = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showUpdateDialog(
              context: context,
              currentVersion: '0.1.1',
              update: UpdateCheckResult.fromMap({
                'latestVersion': '0.1.2',
                'notes': List.filled(25, '- Fixed file transfer').join('\n'),
                'htmlUrl': 'https://example.com',
              }),
              onUpdateNow: () => updateStarted = true,
              onOpenUrl: (_) {},
            ),
            child: const Text('Show update'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show update'));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(updateStarted, isTrue);
  });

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

  test('Only an address-only favorite falls back to matching by host', () {
    final saved = SavedDevice(
      id: 'OLD_ID',
      name: '我的笔记本',
      originalName: 'DESKTOP-WIN',
      host: '10.194.97.127',
      port: 5684,
      kind: 'computer',
      customName: true,
      savedAtMs: 1,
    );

    // 1. Same IP but rotated ID and renamed peer
    final sameIpNewId = PeerDevice.fromJson({
      'id': 'NEW_ID',
      'name': 'DESKTOP-NEW',
      'host': '10.194.97.127',
      'port': 5684,
      'kind': 'computer',
      'online': true,
      'accepts': true,
      'seen_secs_ago': 1,
    });
    expect(saved.matchesHost(sameIpNewId), isTrue);
    expect(saved.matchesPeer(sameIpNewId), isFalse);
    expect(saved.copyWith(id: '').matchesPeer(sameIpNewId), isTrue);

    // A remembered name is display metadata, not a stable identity.
    final movedIpNewIdSameName = PeerDevice.fromJson({
      'id': 'NEW_ID_2',
      'name': 'DESKTOP-WIN',
      'host': '10.195.88.99',
      'port': 5684,
      'kind': 'computer',
      'online': true,
      'accepts': true,
      'seen_secs_ago': 1,
    });
    expect(saved.matchesPeer(movedIpNewIdSameName), isFalse);
    expect(saved.copyWith(id: '').matchesPeer(movedIpNewIdSameName), isFalse);
    expect(
      saved.copyWith(id: 'NEW_ID_2').matchesPeer(movedIpNewIdSameName),
      isTrue,
    );
  });
}
