import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hashare/core/app_controller.dart';
import 'package:hashare/core/models.dart';
import 'package:hashare/ui/history_page.dart';
import 'package:hashare/ui/transfer_page.dart';

void main() {
  testWidgets('phone saved device strip and retry card fit 320dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1450);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = AppController();
    addTearDown(app.dispose);
    app.savedDevices = [
      SavedDevice.fromJson({
        'name': 'Very long desktop device name',
        'host': '10.0.0.1',
      }),
    ];
    app.failedSends.add((
      host: '192.168.100.111',
      port: 5684,
      paths: ['/cache/report.pdf'],
    ));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransferPage(
            controller: app,
            useTwoColumn: false,
            hasBottomBar: true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final wide in [false, true]) {
    testWidgets('history filters, groups and selects rows wide=$wide', (
      tester,
    ) async {
      tester.view.physicalSize = Size(wide ? 1100 : 320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = AppController();
      addTearDown(app.dispose);
      app.history = [
        for (int i = 0; i < 3; i++)
          HistoryRecord.fromJson({
            'rowId': '$i',
            'files': i == 2 ? 'image.png' : 'report.pdf',
            'time': '2026-12-10 12:03:02',
            'direction': i == 2 ? '接收' : '发送',
            'status': i == 2 ? '成功' : '失败',
            'peer': 'Tablet',
            'note': 'timeout',
          }),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HistoryPage(
              controller: app,
              useTwoColumn: wide,
              hasBottomBar: !wide,
            ),
          ),
        ),
      );
      expect(find.textContaining('×2'), findsOneWidget);
      await tester.tap(find.text('失败'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('image.png'), findsNothing);
      await tester.longPress(find.text('report.pdf').first);
      await tester.pump();
      expect(find.text('已选 2 条'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
