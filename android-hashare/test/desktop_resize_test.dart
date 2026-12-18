import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hashare/core/app_controller.dart';
import 'package:hashare/main.dart';
import 'package:hashare/ui/desktop_tabs.dart';
import 'package:hashare/ui/settings_page.dart';
import 'package:hashare/ui/transfer_page.dart';

void main() {
  testWidgets(
    'resizing lays out just the active desktop tab and preserves state',
    (tester) async {
      final layouts = [0, 0, 0];
      Widget shell(int active, double width) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: 420,
            child: DesktopTabs(
              index: active,
              children: [
                for (var i = 0; i < 3; i++)
                  LayoutBuilder(
                    builder: (_, constraints) {
                      layouts[i]++;
                      return ListView.builder(
                        key: ValueKey('list$i'),
                        itemExtent: 60,
                        itemCount: 100,
                        itemBuilder: (_, row) => Text('tab $i row $row'),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpWidget(shell(0, 700));
      expect(layouts, [1, 0, 0]);
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      final list = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      final state = tester.state(list);
      expect(find.text('tab 0 row 0'), findsNothing);
      await tester.pumpWidget(shell(2, 700));
      await tester.pumpAndSettle();
      expect(find.text('tab 2 row 0'), findsOneWidget);
      final before = List.of(layouts);
      for (var w = 699; w > 679; w--) {
        await tester.pumpWidget(shell(2, w.toDouble()));
      }
      expect(layouts[0], before[0]);
      expect(layouts[1], before[1]);
      expect(layouts[2], greaterThan(before[2]));
      await tester.pumpWidget(shell(0, 680));
      await tester.pumpAndSettle();
      expect(tester.state(list), same(state));
      expect(find.text('tab 0 row 0'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('switching desktop navigation anchors preserves the active tab', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 650);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = AppController()
      ..initialized = true
      ..autoCheckUpdate = false;
    await tester.pumpWidget(HaShareApp(controller: c));
    await tester.pumpAndSettle();
    final transfer = tester.state(find.byType(TransferPage));
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    for (final size in [
      const Size(870, 580),
      const Size(660, 840),
      const Size(680, 420),
      const Size(960, 600),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(tester.widget<DesktopTabs>(find.byType(DesktopTabs)).index, 2);
      expect(tester.takeException(), isNull);
    }
    c.onSharedFileImport!();
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(TransferPage)), same(transfer));
    expect(
      tester.widget<TransferPage>(find.byType(TransferPage)).active,
      isTrue,
    );
  }, skip: !Platform.isWindows && !Platform.isLinux);
}
