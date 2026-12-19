import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hashare/core/app_controller.dart';
import 'package:hashare/core/models.dart';
import 'package:hashare/core/pairing.dart';
import 'package:hashare/ui/transfer_page.dart';
import 'package:hashare/ui/liquid_glass.dart';

void main() {
  test('pair cards require LAN IP, valid port, device ID and full key', () {
    final card = PairCard(
      '测试平板',
      '10.195.175.141',
      5684,
      'ABCDEF123456',
      'ab' * 32,
    );
    expect(PairCard.parse(card.encode())?.key, card.key);
    expect(
      PairCard.parse(card.encode().replaceFirst(card.host, '127.0.0.1')),
      isNull,
    );
    expect(
      PairCard.parse(card.encode().replaceFirst(card.host, '1.2.3.4')),
      isNull,
    );
    expect(PairCard.parse(card.encode().replaceFirst('5684', '0')), isNull);
    expect(
      PairCard.parse(card.encode().replaceFirst(card.key, 'ABCD')),
      isNull,
    );
    expect(PairCard.parse('https://example.org'), isNull);
  });
  for (final size in [
    const Size(320, 760),
    const Size(640, 1024),
    const Size(1100, 700),
  ]) {
    testWidgets('full device names and compact management at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController();
      addTearDown(c.dispose);
      const name = '设计工作室的 MateBook E Go 2023 · Windows ARM64';
      c.savedDevices = [
        SavedDevice.fromJson({
          'name': name,
          'host': '10.194.97.127',
          'kind': 'computer',
        }),
        SavedDevice.fromJson({
          'name': '我的手机',
          'host': '10.194.97.129',
          'kind': 'phone',
        }),
      ];
      final mode = size.width == 640
          ? LiquidGlassMode.off
          : size.width == 320
          ? LiquidGlassMode.standard
          : LiquidGlassMode.ultra;
      await tester.pumpWidget(
        LiquidGlassScope(
          mode: mode,
          child: MaterialApp(
            theme: size.width == 320 ? ThemeData.light() : ThemeData.dark(),
            home: Scaffold(
              body: TransferPage(
                controller: c,
                useTwoColumn: size.width > 800,
                hasBottomBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.ensureVisible(find.text(name));
      expect(tester.widget<Text>(find.text(name)).maxLines, isNull);
      await tester.tap(find.byTooltip('管理设备').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final sheet = find.byType(GlassMenuSurface);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.byType(BackdropFilter)),
        mode.enabled ? findsOneWidget : findsNothing,
      );
      expect(
        find.descendant(of: sheet, matching: find.text(name)),
        findsOneWidget,
      );
      expect(find.text('10.194.97.127:5684'), findsOneWidget);
      expect(find.text('发送文件'), findsOneWidget);
      expect(find.text('移出我的设备'), findsOneWidget);
      expect(find.text('编辑设备'), findsOneWidget);
      expect(tester.getSize(find.byType(BottomSheet)).height, lessThan(490));
      expect(tester.takeException(), isNull);
    });
  }
}
