// The floating tab bar and the space under the last item, on an iPhone with
// a home indicator (393 x 852 pt, 59 pt top and 34 pt bottom insets).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:ranch_management/main.dart';

void main() {
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('vimo_layout_');
    Hive.init(directory.path);
    for (final name in backupBoxNames) {
      await Hive.openBox(name);
    }
    await Hive.box('settings').putAll({
      'currentUser': 'Tester',
      'currentRole': 'Admin',
      'languageMode': 'Tamil',
      'workspaceSyncEnabled': false,
    });
  });
  tearDownAll(() async {
    await Future.any<void>([
      Hive.close(),
      Future<void>.delayed(const Duration(seconds: 3)),
    ]);
    try {
      await directory.delete(recursive: true);
    } catch (_) {}
  });

  test('the bar floats just above the home indicator', () {
    expect(floatingBarBottomGap(34), 22);
    expect(floatingBarBottomGap(20), 12);
    expect(floatingBarBottomGap(0), 12);
  });

  testWidgets('home tab: bar low, no empty band under the last cards', (
    tester,
  ) async {
    await tester.runAsync(
      () => savePurpose('Ranch', defaultNavigation('Ranch')),
    );
    tester.view.physicalSize = const Size(393 * 3, 852 * 3);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 59 * 3, bottom: 34 * 3);
    tester.view.viewPadding = const FakeViewPadding(
      top: 59 * 3,
      bottom: 34 * 3,
    );
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: MainShell()));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    final bar = tester.renderObject<RenderBox>(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == '_NavBar'),
    );
    final barTop = bar.localToGlobal(Offset.zero).dy;
    final barBottom = barTop + bar.size.height;
    expect(852 - barBottom, 22, reason: 'just above the home indicator');

    // Scroll to the end: the last item ends just above the Add button,
    // not a whole bar height higher.
    final list = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pump(const Duration(milliseconds: 300));
    RenderSliverMultiBoxAdaptor? sliver;
    void find_(RenderObject r) {
      if (sliver != null) return;
      if (r is RenderSliverMultiBoxAdaptor) {
        sliver = r;
        return;
      }
      r.visitChildren(find_);
    }

    find_(list.context.findRenderObject()!);
    final last = sliver!.lastChild!;
    final lastBottom = last.localToGlobal(Offset(0, last.size.height)).dy;
    final gap = barTop - lastBottom;
    expect(gap, inInclusiveRange(Space.s56, Space.s88 + Space.s12));
    // The grid of tiles carries no hidden inset of its own.
    for (final grid in tester.widgetList<GridView>(find.byType(GridView))) {
      expect(grid.padding, EdgeInsets.zero);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
