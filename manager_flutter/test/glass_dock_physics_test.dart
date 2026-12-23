import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manager_flutter/nav/glass_dock.dart';
import 'package:manager_flutter/onetools/glass.dart';
import 'package:manager_flutter/theme/app_theme.dart';

void main() {
  const destinations = <NavigationDestination>[
    NavigationDestination(
      icon: Icon(Icons.home_outlined),
      selectedIcon: Icon(Icons.home_rounded),
      label: '首页',
    ),
    NavigationDestination(
      icon: Icon(Icons.tune_rounded),
      selectedIcon: Icon(Icons.tune_rounded),
      label: '能力',
    ),
    NavigationDestination(
      icon: Icon(Icons.troubleshoot_rounded),
      selectedIcon: Icon(Icons.troubleshoot_rounded),
      label: '诊断',
    ),
    NavigationDestination(
      icon: Icon(Icons.workspace_premium_outlined),
      selectedIcon: Icon(Icons.workspace_premium_rounded),
      label: '独家',
    ),
    NavigationDestination(
      icon: Icon(Icons.settings_outlined),
      selectedIcon: Icon(Icons.settings_rounded),
      label: '设置',
    ),
  ];

  Widget buildDockHost({
    required ValueChanged<int> onSelected,
    int initialIndex = 0,
    Brightness brightness = Brightness.dark,
    bool disableAnimations = false,
    Widget body = const SizedBox.expand(),
  }) {
    var currentIndex = initialIndex;
    return MaterialApp(
      theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
      builder: disableAnimations
          ? (context, child) {
              final media =
                  MediaQuery.maybeOf(context) ?? const MediaQueryData();
              return MediaQuery(
                data: media.copyWith(disableAnimations: true),
                child: child!,
              );
            }
          : null,
      home: StatefulBuilder(
        builder: (context, setState) {
          return Scaffold(
            extendBody: true,
            resizeToAvoidBottomInset: false,
            body: body,
            bottomNavigationBar: GlassDock(
              selectedIndex: currentIndex,
              onDestinationSelected: (index) {
                setState(() => currentIndex = index);
                onSelected(index);
              },
              destinations: destinations,
            ),
          );
        },
      ),
    );
  }

  group('GlassDock（OneTools v1.1.9 液态悬浮胶囊）物理与验收门禁', () {
    testWidgets(
      '结构与命中断言：无 NavigationBar / Divider，所有 Tab 标签唯一且包含选中项在内全部 hitTestable',
      (tester) async {
        await tester.pumpWidget(buildDockHost(onSelected: (_) {}));
        await tester.pump();

        expect(find.byType(NavigationBar), findsNothing);
        expect(find.byType(Divider), findsNothing);
        for (final dest in destinations) {
          expect(
            find.text(dest.label),
            findsOneWidget,
            reason: '水滴内激活图文由 CustomPainter 绘制，禁止复制 Text 节点',
          );
          expect(
            find.text(dest.label).hitTestable(),
            findsOneWidget,
            reason: '_PaintOnlyInvertedClip 仅裁剪绘制不拦 hitTest，选中格必须可命中',
          );
        }
      },
    );

    testWidgets('从第 0 格按下横滑至最后一格松手：水滴膨出 64dp 外框并触发切页，收口后精确回到 56.0 且主胶囊尺寸不变', (
      tester,
    ) async {
      final selectedLog = <int>[];
      await tester.pumpWidget(buildDockHost(onSelected: selectedLog.add));
      await tester.pump();

      final barFinder = find.byKey(kGlassDockBarKey);
      final dropletBoxFinder = find.descendant(
        of: find.byKey(kGlassDockIndicatorKey),
        matching: find.byType(DecoratedBox),
      );
      final initialBarSize = tester.getSize(barFinder);
      final initialBarRect = tester.getRect(barFinder);
      final initialDroplet = tester.getRect(dropletBoxFinder);
      expect(initialBarSize.height, Glass.dockHeight);
      expect(initialDroplet.height, Glass.dockIndicatorHeight);

      final firstTabCenter = tester.getCenter(find.text('首页'));
      final lastTabCenter = tester.getCenter(find.text('设置'));
      final startPoint = Offset(firstTabCenter.dx, initialBarRect.center.dy);
      final endPoint = Offset(lastTabCenter.dx, initialBarRect.center.dy);

      final gesture = await tester.startGesture(startPoint);
      await tester.pump(const Duration(milliseconds: 32));

      const steps = 12;
      final stepDelta = Offset((endPoint.dx - startPoint.dx) / steps, 0.0);
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(stepDelta);
        await tester.pump(const Duration(milliseconds: 16));
      }

      // 拖拽途中：水滴溢出 64dp 主胶囊外框并跟手滑向右侧。
      final draggingDroplet = tester.getRect(dropletBoxFinder);
      expect(
        draggingDroplet.height,
        greaterThan(Glass.dockHeight),
        reason: '独立水滴应膨出至 64dp 主胶囊上下边缘之外',
      );
      expect(draggingDroplet.center.dx, greaterThan(initialBarRect.center.dx));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(selectedLog, <int>[destinations.length - 1]);

      final settledBarSize = tester.getSize(barFinder);
      final settledBarRect = tester.getRect(barFinder);
      final settledDroplet = tester.getRect(dropletBoxFinder);
      expect(settledBarSize, initialBarSize);
      expect(settledBarRect, initialBarRect);
      final expectedSlotWidth =
          (initialBarRect.width - Glass.dockTabInset * 2) / destinations.length;
      final expectedLastSlotCenter =
          initialBarRect.left +
          Glass.dockTabInset +
          (destinations.length - 0.5) * expectedSlotWidth;
      expect(settledDroplet.height, closeTo(Glass.dockIndicatorHeight, 0.5));
      expect(settledDroplet.center.dx, closeTo(expectedLastSlotCenter, 0.5));
    });

    testWidgets(
      '拖拽中途整棵 GlassDock 仍仅有 1 个 BackdropFilter(blur 8)，水滴内仍仅有 1 个 DecoratedBox',
      (tester) async {
        await tester.pumpWidget(
          buildDockHost(brightness: Brightness.light, onSelected: (_) {}),
        );
        await tester.pump();

        final barRect = tester.getRect(find.byKey(kGlassDockBarKey));
        final firstTabCenter = tester.getCenter(find.text('首页'));
        final thirdTabCenter = tester.getCenter(find.text('诊断'));
        final startPoint = Offset(firstTabCenter.dx, barRect.center.dy);
        final midPoint = Offset(thirdTabCenter.dx, barRect.center.dy);

        final gesture = await tester.startGesture(startPoint);
        await tester.pump(const Duration(milliseconds: 24));

        const steps = 6;
        final stepDelta = Offset((midPoint.dx - startPoint.dx) / steps, 0.0);
        for (var i = 0; i < steps; i++) {
          await gesture.moveBy(stepDelta);
          await tester.pump(const Duration(milliseconds: 16));
        }

        final backdropFinder = find.descendant(
          of: find.byType(GlassDock),
          matching: find.byType(BackdropFilter),
        );
        expect(backdropFinder, findsOneWidget);

        final backdrop = tester.widget<BackdropFilter>(backdropFinder);
        final filterDesc = backdrop.filter.toString();
        expect(filterDesc, contains('blur(8.0, 8.0'));
        expect(filterDesc, isNot(contains('matrix')));
        expect(filterDesc, isNot(contains('compose')));

        final indicatorDecoratedFinder = find.descendant(
          of: find.byKey(kGlassDockIndicatorKey),
          matching: find.byType(DecoratedBox),
        );
        expect(indicatorDecoratedFinder, findsOneWidget);

        final indicatorDecoration =
            tester.widget<DecoratedBox>(indicatorDecoratedFinder).decoration
                as BoxDecoration;
        expect(
          indicatorDecoration.borderRadius,
          BorderRadius.circular(Glass.dockIndicatorHeight / 2),
        );
        expect(tester.takeException(), isNull);

        await gesture.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MediaQueryData(disableAnimations: true) 下横滑选 Tab 依然可用且零缩放无异常',
      (tester) async {
        final selectedLog = <int>[];
        await tester.pumpWidget(
          buildDockHost(disableAnimations: true, onSelected: selectedLog.add),
        );
        await tester.pump();

        expect(
          MediaQuery.disableAnimationsOf(
            tester.element(find.byType(GlassDock)),
          ),
          isTrue,
        );

        final barFinder = find.byKey(kGlassDockBarKey);
        final dropletBoxFinder = find.descendant(
          of: find.byKey(kGlassDockIndicatorKey),
          matching: find.byType(DecoratedBox),
        );
        final initialBarRect = tester.getRect(barFinder);
        final firstTabCenter = tester.getCenter(find.text('首页'));
        final fourthTabCenter = tester.getCenter(find.text('独家'));
        final startPoint = Offset(firstTabCenter.dx, initialBarRect.center.dy);
        final targetPoint = Offset(
          fourthTabCenter.dx,
          initialBarRect.center.dy,
        );

        final gesture = await tester.startGesture(startPoint);
        await tester.pump(const Duration(milliseconds: 16));

        const steps = 8;
        final stepDelta = Offset((targetPoint.dx - startPoint.dx) / steps, 0.0);
        for (var i = 0; i < steps; i++) {
          await gesture.moveBy(stepDelta);
          await tester.pump(const Duration(milliseconds: 16));
        }

        expect(tester.getRect(barFinder), initialBarRect);
        expect(
          tester.getRect(dropletBoxFinder).height,
          Glass.dockIndicatorHeight,
        );

        await gesture.up();
        await tester.pump();
        expect(tester.takeException(), isNull);

        expect(selectedLog, <int>[3]);
        final settledDroplet = tester.getRect(dropletBoxFinder);
        expect(settledDroplet.height, Glass.dockIndicatorHeight);
        expect(settledDroplet.center.dx, closeTo(targetPoint.dx, 2.0));
      },
    );

    testWidgets('软键盘真可见判别：仅有残留 viewInsets 无焦点时底栏仍在；输入框聚焦后收起', (tester) async {
      final physical = 360.0 * tester.view.devicePixelRatio;
      tester.view.viewInsets = FakeViewPadding(bottom: physical);
      addTearDown(tester.view.resetViewInsets);

      await tester.pumpWidget(
        buildDockHost(
          body: const Center(child: TextField()),
          onSelected: (_) {},
        ),
      );
      await tester.pump();

      expect(find.byKey(kGlassDockBarKey), findsOneWidget);

      await tester.tap(find.byType(TextField));
      await tester.pump();

      expect(find.byKey(kGlassDockBarKey), findsNothing);
      expect(find.byType(GlassDock), findsOneWidget);
    });
  });
}
