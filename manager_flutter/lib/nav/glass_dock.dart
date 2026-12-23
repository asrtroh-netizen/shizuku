import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:manager_flutter/nav/ime_visibility.dart';
import 'package:manager_flutter/onetools/glass.dart';

/// 居中液态悬浮胶囊底栏 —— 完整移植自 OneTools v1.1.9 / `HSSkyBoy/AppMarket`
/// `FloatingBottomBar`（源自 `compose-miuix-ui` / `Kyant0/AndroidLiquidGlass`，Apache-2.0）。
///
/// 彻底抛弃 M3 `NavigationBar` 整宽底栏壳：
/// 1. 居中紧凑胶囊（高 64dp，5 格单格最宽 64dp，≤4 格最宽 76dp，左右留出通透悬浮空气感）；
/// 2. 0ms 零死区按压 + 全栏横向连续跟手拖拽选 Tab（统一 `DampedDrag` 单 Ticker 弹簧状态机）；
/// 3. 液态水滴滑块独立于 64dp 主胶囊裁剪层之外，按压/拖拽时沿欠阻尼弹簧膨出至
///    `78/56 ≈ 1.39x`（上下溢出主胶囊外框），叠加对称速度 Squash & Stretch 与顶部真 `InnerShadow`；
/// 4. 水滴内部绘制反向位移 + `1.14x` 光学放大的激活态图文，同时对底层中性态图文做
///    `PathFillType.evenOdd` 仅绘制层镂空裁切，跨格滑过时呈连续光学放大镜效果且零重影；
/// 5. 触点径向追光（`BlendMode.plus`）跟随水滴实时中心，整座胶囊岛随按压微呼吸放大
///    并随横滑产生 `±4dp` 橡皮筋位移。
class GlassDock extends StatefulWidget {
  const GlassDock({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavigationDestination> destinations;

  @override
  State<GlassDock> createState() => _GlassDockState();
}

/// 测试用：居中悬浮胶囊主体（64dp 高，不含外部安全区边距）。
@visibleForTesting
const Key kGlassDockBarKey = Key('glass-dock-bar');

/// 测试用：液态水滴滑块盒子（静止 56dp 高，按压/拖拽时按弹簧膨出至 ~78dp）。
@visibleForTesting
const Key kGlassDockIndicatorKey = Key('glass-dock-indicator');

/// 测试用：底栏外框双峰镜面高光描边。
@visibleForTesting
const Key kGlassDockRimKey = Key('glass-dock-rim');

class _GlassDockState extends State<GlassDock>
    with SingleTickerProviderStateMixin {
  // 对齐 AppMarket DampedDragAnimation.kt / FloatingBottomBar.kt / InteractiveHighlight.kt 物理参数：
  // - valueAnimation / pressProgress: spring(ζ=1.0, k=1000) -> damping = 2*sqrt(1000) ≈ 63.25
  // - scaleX: spring(ζ=0.6, k=250) -> damping ≈ 18.97
  // - scaleY: spring(ζ=0.7, k=250) -> damping ≈ 22.14
  // - velocity: spring(ζ=0.5, k=300) -> damping ≈ 17.32
  // - panelOffset: spring(ζ=1.0, k=300) -> damping ≈ 34.64
  // - highlightPress: spring(ζ=0.5, k=300) -> damping ≈ 17.32
  static const SpringDescription _criticalSpring = SpringDescription(
    mass: 1.0,
    stiffness: 1000.0,
    damping: 63.25,
  );
  static const SpringDescription _scaleXSpringDesc = SpringDescription(
    mass: 1.0,
    stiffness: 250.0,
    damping: 18.97,
  );
  static const SpringDescription _scaleYSpringDesc = SpringDescription(
    mass: 1.0,
    stiffness: 250.0,
    damping: 22.14,
  );
  static const SpringDescription _velocitySpringDesc = SpringDescription(
    mass: 1.0,
    stiffness: 300.0,
    damping: 17.32,
  );
  static const SpringDescription _offsetSpringDesc = SpringDescription(
    mass: 1.0,
    stiffness: 300.0,
    damping: 34.64,
  );
  static const SpringDescription _highlightSpringDesc = SpringDescription(
    mass: 1.0,
    stiffness: 300.0,
    damping: 17.32,
  );

  /// AppMarket `pressedScale = 78f / 56f`（水滴从 56dp 膨出至 78dp）。
  static const double _pressedScale = 78.0 / 56.0;
  static const double _barBreathGrowPx = 16.0;
  static const double _rubberBandMaxPx = 4.0;
  static const double _bottomMargin = Glass.dockBottomGap;
  static const double _dockBlurSigma = Glass.blurDock;

  late final Ticker _ticker;
  final ValueNotifier<int> _tickEpoch = ValueNotifier<int>(0);

  final _Spring1D _valueSpring = _Spring1D(
    description: _criticalSpring,
    initialValue: 0.0,
    tolerance: const Tolerance(distance: 0.001, velocity: 0.01),
  );
  final _Spring1D _pressSpring = _Spring1D(
    description: _criticalSpring,
    initialValue: 0.0,
    tolerance: const Tolerance(distance: 0.001, velocity: 0.01),
  );
  final _Spring1D _scaleXSpring = _Spring1D(
    description: _scaleXSpringDesc,
    initialValue: 1.0,
    tolerance: const Tolerance(distance: 0.001, velocity: 0.01),
  );
  final _Spring1D _scaleYSpring = _Spring1D(
    description: _scaleYSpringDesc,
    initialValue: 1.0,
    tolerance: const Tolerance(distance: 0.001, velocity: 0.01),
  );
  final _Spring1D _velocitySpring = _Spring1D(
    description: _velocitySpringDesc,
    initialValue: 0.0,
    tolerance: const Tolerance(distance: 0.01, velocity: 0.1),
  );
  final _Spring1D _offsetSpring = _Spring1D(
    description: _offsetSpringDesc,
    initialValue: 0.0,
    tolerance: const Tolerance(distance: 0.2, velocity: 1.0),
  );
  final _Spring1D _highlightSpring = _Spring1D(
    description: _highlightSpringDesc,
    initialValue: 0.0,
    tolerance: const Tolerance(distance: 0.001, velocity: 0.01),
  );

  int? _activePointer;
  double _lastPointerX = 0.0;
  double _dragTargetValue = 0.0;
  double _rawPanelDrag = 0.0;
  int _hoverIndex = 0;
  bool _pendingReleaseAfterSnap = false;
  double _barWidth = 0.0;
  double _tabWidth = 0.0;
  Duration? _lastTickElapsed;

  int get _count => widget.destinations.length;

  int get _maxIndex => math.max(0, _count - 1);

  @override
  void initState() {
    super.initState();
    final initial = widget.selectedIndex.clamp(0, _maxIndex);
    _hoverIndex = initial;
    _dragTargetValue = initial.toDouble();
    _valueSpring.snapTo(_dragTargetValue);
    _ticker = createTicker(_onTick);
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(covariant GlassDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    final clamped = widget.selectedIndex.clamp(0, _maxIndex);
    if (oldWidget.destinations.length != widget.destinations.length) {
      _activePointer = null;
      _hoverIndex = clamped;
      _dragTargetValue = clamped.toDouble();
      _resetAllSpringsToRest(_dragTargetValue);
      return;
    }
    if (oldWidget.selectedIndex == widget.selectedIndex) return;

    _hoverIndex = clamped;
    _dragTargetValue = clamped.toDouble();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce) {
      _resetAllSpringsToRest(_dragTargetValue);
      return;
    }
    // 外部切页（如深链或点击回调写回）：若当前未按压且水滴尚未到位，触发水滴飞跃。
    if (_activePointer == null &&
        (_valueSpring.value - _dragTargetValue).abs() > 0.001) {
      _startPress(withHighlight: false);
      _valueSpring.animateTo(_dragTargetValue);
      _scheduleRelease();
    } else if (_activePointer == null) {
      _valueSpring.animateTo(_dragTargetValue);
      _ensureTickerRunning();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    _ticker.dispose();
    _tickEpoch.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  bool get _hasActiveSprings =>
      _valueSpring.isAnimating ||
      _pressSpring.isAnimating ||
      _scaleXSpring.isAnimating ||
      _scaleYSpring.isAnimating ||
      _velocitySpring.isAnimating ||
      _offsetSpring.isAnimating ||
      _highlightSpring.isAnimating ||
      _pendingReleaseAfterSnap;

  void _ensureTickerRunning() {
    if (!_ticker.isActive) {
      _lastTickElapsed = null;
      unawaited(_ticker.start());
    }
  }

  void _stopTickerIfIdle() {
    if (_activePointer == null && !_hasActiveSprings) {
      if (_ticker.isActive) {
        _ticker.stop();
      }
      _lastTickElapsed = null;
    }
  }

  void _resetAllSpringsToRest(double restTabValue) {
    _pendingReleaseAfterSnap = false;
    _rawPanelDrag = 0.0;
    _valueSpring.snapTo(restTabValue);
    _pressSpring.snapTo(0.0);
    _scaleXSpring.snapTo(1.0);
    _scaleYSpring.snapTo(1.0);
    _velocitySpring.snapTo(0.0);
    _offsetSpring.snapTo(0.0);
    _highlightSpring.snapTo(0.0);
    _stopTickerIfIdle();
    _tickEpoch.value++;
  }

  void _startPress({bool withHighlight = true}) {
    _pendingReleaseAfterSnap = false;
    _pressSpring.animateTo(1.0);
    _scaleXSpring.animateTo(_pressedScale);
    _scaleYSpring.animateTo(_pressedScale);
    if (withHighlight) {
      _highlightSpring.animateTo(1.0);
    }
    _ensureTickerRunning();
    _tickEpoch.value++;
  }

  void _scheduleRelease() {
    final span = math.max(1.0, _maxIndex.toDouble());
    final threshold = span * 0.025;
    if ((_valueSpring.value - _valueSpring.target).abs() > threshold) {
      _pendingReleaseAfterSnap = true;
      _ensureTickerRunning();
    } else {
      _startReleaseSprings();
    }
  }

  void _startReleaseSprings() {
    _pendingReleaseAfterSnap = false;
    _pressSpring.animateTo(0.0);
    _scaleXSpring.animateTo(1.0);
    _scaleYSpring.animateTo(1.0);
    _velocitySpring.animateTo(0.0);
    _highlightSpring.animateTo(0.0);
    if (_hasActiveSprings) {
      _ensureTickerRunning();
    } else {
      _stopTickerIfIdle();
    }
  }

  void _onTick(Duration elapsed) {
    final previous = _lastTickElapsed;
    _lastTickElapsed = elapsed;
    if (previous == null) {
      _tickEpoch.value++;
      return;
    }
    final dtSec = ((elapsed - previous).inMicroseconds / 1000000.0).clamp(
      0.001,
      0.05,
    );
    final prevValue = _valueSpring.value;

    _valueSpring.step(dtSec);
    _pressSpring.step(dtSec);
    _scaleXSpring.step(dtSec);
    _scaleYSpring.step(dtSec);
    _offsetSpring.step(dtSec);
    _highlightSpring.step(dtSec);

    // 对齐 DampedDragAnimation.updateVelocity：归一化速度驱动对称 Squash & Stretch。
    if (_valueSpring.isAnimating) {
      final span = math.max(1.0, _maxIndex.toDouble());
      final rawSpeed = (_valueSpring.value - prevValue) / dtSec / span;
      _velocitySpring.snapTo(rawSpeed.clamp(-30.0, 30.0));
    } else {
      if (_velocitySpring.value.abs() > 0.01 && !_velocitySpring.isAnimating) {
        _velocitySpring.animateTo(0.0);
      }
      _velocitySpring.step(dtSec);
    }

    // 延迟收口：对齐 DampedDragAnimation.release()，水滴到达目标 97.5% 后再收口落座。
    if (_pendingReleaseAfterSnap) {
      final span = math.max(1.0, _maxIndex.toDouble());
      final threshold = span * 0.025;
      final arrived =
          !_valueSpring.isAnimating ||
          (_valueSpring.value - _valueSpring.target).abs() <= threshold;
      if (arrived) {
        _startReleaseSprings();
      }
    }

    _tickEpoch.value++;
    _stopTickerIfIdle();
  }

  int _indexAtLocalX(double localX, bool isLtr) {
    if (_tabWidth <= 0 || _count <= 0) return widget.selectedIndex;
    final logicalX = isLtr ? localX : _barWidth - localX;
    return ((logicalX - Glass.dockTabInset) / _tabWidth).floor().clamp(
      0,
      _maxIndex,
    );
  }

  void _handlePointerDown(PointerDownEvent event, bool isLtr, bool reduce) {
    if (_count <= 0 || _tabWidth <= 0) return;
    _activePointer = event.pointer;
    _lastPointerX = event.localPosition.dx;
    _rawPanelDrag = 0.0;
    final idx = _indexAtLocalX(event.localPosition.dx, isLtr);
    _hoverIndex = idx;
    _dragTargetValue = idx.toDouble();
    if (reduce) {
      _valueSpring.snapTo(_dragTargetValue);
      _tickEpoch.value++;
      return;
    }
    _valueSpring.animateTo(_dragTargetValue);
    _startPress(withHighlight: true);
  }

  void _handlePointerMove(PointerMoveEvent event, bool isLtr, bool reduce) {
    if (_activePointer != event.pointer || _tabWidth <= 0 || _count <= 0) {
      return;
    }
    final currentX = event.localPosition.dx;
    final dx = currentX - _lastPointerX;
    _lastPointerX = currentX;
    if (dx == 0.0) return;

    final inBounds = currentX >= 0.0 && currentX <= _barWidth;
    if (!inBounds) return;

    final dir = isLtr ? 1.0 : -1.0;
    _dragTargetValue = (_dragTargetValue + (dx / _tabWidth) * dir).clamp(
      0.0,
      _maxIndex.toDouble(),
    );
    final nextHover = _dragTargetValue.round().clamp(0, _maxIndex);
    if (nextHover != _hoverIndex) {
      _hoverIndex = nextHover;
      unawaited(HapticFeedback.selectionClick());
    }

    if (reduce) {
      _valueSpring.snapTo(_dragTargetValue);
      _tickEpoch.value++;
      return;
    }

    _valueSpring.animateTo(_dragTargetValue);
    _rawPanelDrag += dx;
    _offsetSpring.snapTo(_rawPanelDrag);
    _ensureTickerRunning();
    _tickEpoch.value++;
  }

  void _handlePointerUp(PointerUpEvent event, bool reduce) {
    if (_activePointer != event.pointer) return;
    _activePointer = null;
    final targetIndex = _dragTargetValue.round().clamp(0, _maxIndex);
    _hoverIndex = targetIndex;
    _dragTargetValue = targetIndex.toDouble();
    if (targetIndex != widget.selectedIndex) {
      unawaited(HapticFeedback.selectionClick());
      widget.onDestinationSelected(targetIndex);
    }

    if (reduce) {
      _resetAllSpringsToRest(_dragTargetValue);
      return;
    }

    _valueSpring.animateTo(_dragTargetValue);
    _offsetSpring.animateTo(0.0);
    _scheduleRelease();
    _ensureTickerRunning();
    _tickEpoch.value++;
  }

  void _handlePointerCancel(PointerCancelEvent event, bool reduce) {
    if (_activePointer != event.pointer) return;
    _activePointer = null;
    final fallback = widget.selectedIndex.clamp(0, _maxIndex);
    _hoverIndex = fallback;
    _dragTargetValue = fallback.toDouble();
    if (reduce) {
      _resetAllSpringsToRest(_dragTargetValue);
      return;
    }
    _valueSpring.animateTo(_dragTargetValue);
    _offsetSpring.animateTo(0.0);
    _scheduleRelease();
    _ensureTickerRunning();
    _tickEpoch.value++;
  }

  double _panelOffsetForWidth(double width) {
    if (width <= 0) return 0.0;
    final fraction = (_offsetSpring.value / width).clamp(-1.0, 1.0);
    if (fraction.abs() < 0.0005) return 0.0;
    return _rubberBandMaxPx *
        fraction.sign *
        Curves.easeOut.transform(fraction.abs());
  }

  @override
  Widget build(BuildContext context) {
    // 软键盘弹出时收起悬浮底栏，避免被垫在键盘顶部形成遮挡。
    if (isSoftwareKeyboardVisible(context)) {
      return const SizedBox.shrink();
    }
    if (_count <= 0) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = Glass.isDark(theme);
    final accent = Glass.accent(scheme);
    final muted = scheme.onSurfaceVariant;
    final systemInsets = MediaQuery.viewPaddingOf(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    final fontFamily = theme.textTheme.bodyMedium?.fontFamily;

    // 居中紧凑悬浮胶囊（对齐 AppMarket MainScreen.kt L364-377）：
    // 5 格时单格宽上限 64dp，<=4 格时上限 76dp，窄屏自动等比收窄零溢出。
    return Padding(
      padding: EdgeInsets.fromLTRB(
        Glass.pageMargin + systemInsets.left,
        0,
        Glass.pageMargin + systemInsets.right,
        _bottomMargin + systemInsets.bottom,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableInner = math.max(
            0.0,
            constraints.maxWidth - Glass.dockTabInset * 2,
          );
          final desiredTabW = _count > 4 ? 64.0 : 76.0;
          final tabWidth = math.min(desiredTabW, availableInner / _count);
          final barWidth = tabWidth * _count + Glass.dockTabInset * 2;
          _tabWidth = tabWidth;
          _barWidth = barWidth;

          return Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1.0,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => _handlePointerDown(e, isLtr, reduce),
              onPointerMove: (e) => _handlePointerMove(e, isLtr, reduce),
              onPointerUp: (e) => _handlePointerUp(e, reduce),
              onPointerCancel: (e) => _handlePointerCancel(e, reduce),
              child: AnimatedBuilder(
                animation: _tickEpoch,
                builder: (context, _) {
                  final press = reduce
                      ? 0.0
                      : _pressSpring.value.clamp(0.0, 1.0);
                  final highlightPress = reduce
                      ? 0.0
                      : _highlightSpring.value.clamp(0.0, 1.0);
                  final value = _valueSpring.value.clamp(
                    0.0,
                    _maxIndex.toDouble(),
                  );
                  final panelOffset = reduce
                      ? 0.0
                      : _panelOffsetForWidth(barWidth);
                  final barScale = (!reduce && barWidth > 0 && press > 0.0005)
                      ? 1.0 + (_barBreathGrowPx / barWidth) * press
                      : 1.0;

                  // 对称速度 Squash & Stretch（修正原版左滑符号反转问题）。
                  final speed = reduce
                      ? 0.0
                      : (_velocitySpring.value / 10.0).abs();
                  final rawScaleX = reduce ? 1.0 : _scaleXSpring.value;
                  final rawScaleY = reduce ? 1.0 : _scaleYSpring.value;
                  final effScaleX =
                      rawScaleX / (1.0 - (speed * 0.75).clamp(0.0, 0.20));
                  final effScaleY =
                      rawScaleY * (1.0 - (speed * 0.25).clamp(0.0, 0.20));

                  final progressOffset = value * tabWidth;
                  final pillLeft = isLtr
                      ? Glass.dockTabInset + progressOffset
                      : barWidth -
                            Glass.dockTabInset -
                            tabWidth -
                            progressOffset;
                  final pillRectInBar = Rect.fromLTWH(
                    pillLeft,
                    Glass.dockTabInset,
                    tabWidth,
                    Glass.dockIndicatorHeight,
                  );

                  final barSurfaceColor =
                      (dark
                              ? scheme.surfaceContainerHigh
                              : scheme.surfaceContainerLowest)
                          .withValues(alpha: dark ? 0.44 : 0.68);

                  final barRadius = BorderRadius.circular(Glass.radiusDock);
                  final pillRadius = BorderRadius.circular(
                    Glass.dockIndicatorHeight / 2,
                  );

                  final restPillFill = dark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.black.withValues(alpha: 0.10);
                  final clearPillFill = dark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.03);
                  final pillBgColor = Color.lerp(
                    restPillFill,
                    clearPillFill,
                    press,
                  )!;

                  final barMatrix = Matrix4.identity();
                  if (panelOffset != 0.0) {
                    barMatrix.translateByDouble(panelOffset, 0.0, 0.0, 1.0);
                  }
                  if (barScale != 1.0) {
                    barMatrix.scaleByDouble(barScale, barScale, 1.0, 1.0);
                  }

                  final dropletMatrix = Matrix4.identity();
                  if (effScaleX != 1.0 || effScaleY != 1.0) {
                    dropletMatrix.scaleByDouble(effScaleX, effScaleY, 1.0, 1.0);
                  }

                  final spotlightX = isLtr
                      ? Glass.dockTabInset + (value + 0.5) * tabWidth
                      : barWidth -
                            Glass.dockTabInset -
                            (value + 0.5) * tabWidth;

                  return SizedBox(
                    width: barWidth,
                    height: Glass.dockHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // 第 1 层：悬浮毛玻璃主胶囊（64dp 高）+ 柔和四周浮影 + 触点径向追光 + 镂空中性图文层
                        Transform(
                          alignment: Alignment.center,
                          transform: barMatrix,
                          child: Container(
                            key: kGlassDockBarKey,
                            width: barWidth,
                            height: Glass.dockHeight,
                            decoration: BoxDecoration(
                              borderRadius: barRadius,
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: dark ? 0.22 : 0.10,
                                  ),
                                  blurRadius: 12,
                                  offset: Offset.zero,
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: barRadius,
                              child: BackdropFilter(
                                filter: ImageFilter.blur(
                                  sigmaX: _dockBlurSigma,
                                  sigmaY: _dockBlurSigma,
                                  tileMode: TileMode.clamp,
                                ),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: barSurfaceColor,
                                    borderRadius: barRadius,
                                  ),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (highlightPress > 0.005)
                                        IgnorePointer(
                                          child: CustomPaint(
                                            painter:
                                                _InteractiveHighlightPainter(
                                                  centerX: spotlightX,
                                                  progress: highlightPress,
                                                  dark: dark,
                                                ),
                                          ),
                                        ),
                                      // 对水滴覆盖区域做仅绘制层 evenOdd 反向镂空：
                                      // 消除水滴内放大激活态图文的底层重影，同时不阻断选中项命中与语义测试。
                                      _PaintOnlyInvertedClip(
                                        holeRect: _scaledRectAroundCenter(
                                          pillRectInBar,
                                          effScaleX,
                                          effScaleY,
                                        ),
                                        radius: Glass.dockIndicatorHeight / 2,
                                        child: Padding(
                                          padding: const EdgeInsets.all(
                                            Glass.dockTabInset,
                                          ),
                                          child: Row(
                                            children: [
                                              for (var i = 0; i < _count; i++)
                                                Expanded(
                                                  child: _DockBaseTabItem(
                                                    destination:
                                                        widget.destinations[i],
                                                    selected:
                                                        i ==
                                                        widget.selectedIndex,
                                                    color: muted,
                                                    onActivate: () {
                                                      if (i !=
                                                          widget
                                                              .selectedIndex) {
                                                        unawaited(
                                                          HapticFeedback.selectionClick(),
                                                        );
                                                        widget
                                                            .onDestinationSelected(
                                                              i,
                                                            );
                                                      }
                                                    },
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      // 主胶囊双峰镜面高光环（-45° 偏角）。
                                      IgnorePointer(
                                        child: CustomPaint(
                                          key: kGlassDockRimKey,
                                          painter: DockRimHighlightPainter(
                                            radius: Glass.radiusDock,
                                            dark: dark,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),

                        // 第 2 层：独立悬浮液态水滴滑块（位于主胶囊裁剪之外，按压时膨出至 78dp 溢出上下边缘！）
                        Positioned(
                          key: kGlassDockIndicatorKey,
                          left: pillLeft + panelOffset,
                          top: Glass.dockTabInset,
                          width: tabWidth,
                          height: Glass.dockIndicatorHeight,
                          child: IgnorePointer(
                            child: Transform(
                              alignment: Alignment.center,
                              transform: dropletMatrix,
                              child: ClipRRect(
                                borderRadius: pillRadius,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: pillBgColor,
                                    borderRadius: pillRadius,
                                  ),
                                  child: CustomPaint(
                                    painter: _LiquidDropletPainter(
                                      destinations: widget.destinations,
                                      tabWidth: tabWidth,
                                      scrollValue: value,
                                      pressProgress: press,
                                      velocityFactor: speed,
                                      accentColor: accent,
                                      dark: dark,
                                      isLtr: isLtr,
                                      fontFamily: fontFamily,
                                      textDirection: Directionality.of(context),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  static Rect _scaledRectAroundCenter(Rect rect, double sx, double sy) {
    if (sx == 1.0 && sy == 1.0) return rect;
    return Rect.fromCenter(
      center: rect.center,
      width: rect.width * sx,
      height: rect.height * sy,
    );
  }
}

/// 主胶囊内的单格中性态项（保留语义与 `find.text` 查找目标，无 M3 NavigationBar 冗余壳）。
class _DockBaseTabItem extends StatelessWidget {
  const _DockBaseTabItem({
    required this.destination,
    required this.selected,
    required this.color,
    required this.onActivate,
  });

  final NavigationDestination destination;
  final bool selected;
  final Color color;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      label: destination.label,
      onTap: onActivate,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconTheme(
            data: IconThemeData(size: 22, color: color),
            child: destination.icon,
          ),
          const SizedBox(height: 1),
          Text(
            destination.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              height: 14 / 11,
              fontWeight: FontWeight.w400,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// 仅绘制层反向水滴镂空裁剪器：
/// 让水滴覆盖区域下的中性灰图文完全让位给水滴内的光学放大激活层，
/// 同时保持 `hitTest` 透传，避免选中格文字被 `ClipPath` 吞掉命中测试。
class _PaintOnlyInvertedClip extends SingleChildRenderObjectWidget {
  const _PaintOnlyInvertedClip({
    required this.holeRect,
    required this.radius,
    super.child,
  });

  final Rect holeRect;
  final double radius;

  @override
  _RenderPaintOnlyInvertedClip createRenderObject(BuildContext context) {
    return _RenderPaintOnlyInvertedClip(holeRect, radius);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPaintOnlyInvertedClip renderObject,
  ) {
    renderObject
      ..holeRect = holeRect
      ..radius = radius;
  }
}

class _RenderPaintOnlyInvertedClip extends RenderProxyBox {
  _RenderPaintOnlyInvertedClip(this._holeRect, this._radius);

  Rect _holeRect;
  double _radius;
  final LayerHandle<ClipPathLayer> _clipHandle = LayerHandle<ClipPathLayer>();

  set holeRect(Rect value) {
    if (_holeRect == value) return;
    _holeRect = value;
    markNeedsPaint();
  }

  set radius(double value) {
    if (_radius == value) return;
    _radius = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(_holeRect, Radius.circular(_radius)));
    _clipHandle.layer = context.pushClipPath(
      needsCompositing,
      offset,
      Offset.zero & size,
      path,
      super.paint,
      oldLayer: _clipHandle.layer,
    );
  }

  @override
  void dispose() {
    _clipHandle.layer = null;
    super.dispose();
  }
}

/// 触点径向追光层（对齐 `AppMarket` `InteractiveHighlight.kt`：`BlendMode.plus`）。
class _InteractiveHighlightPainter extends CustomPainter {
  const _InteractiveHighlightPainter({
    required this.centerX,
    required this.progress,
    required this.dark,
  });

  final double centerX;
  final double progress;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.005 || size.isEmpty) return;
    final rect = Offset.zero & size;
    final baseAlpha = (dark ? 0.06 : 0.08) * progress;
    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.white.withValues(alpha: baseAlpha)
        ..blendMode = BlendMode.plus,
    );

    final cx = centerX.clamp(0.0, size.width);
    final cy = size.height / 2.0;
    final radius = math.max(1.0, size.shortestSide * 1.2);
    final spotColor = Colors.white.withValues(
      alpha: (dark ? 0.14 : 0.18) * progress,
    );
    final shader = RadialGradient(
      center: Alignment.center,
      radius: 1.0,
      stops: const <double>[0.0, 0.5, 1.0],
      colors: <Color>[spotColor, spotColor, Colors.transparent],
    ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: radius));

    canvas.drawRect(
      rect,
      Paint()
        ..shader = shader
        ..blendMode = BlendMode.plus,
    );
  }

  @override
  bool shouldRepaint(covariant _InteractiveHighlightPainter oldDelegate) =>
      oldDelegate.centerX != centerX ||
      oldDelegate.progress != progress ||
      oldDelegate.dark != dark;
}

/// 液态水滴内容、顶部真 `InnerShadow`、双峰镜面高光与瞬态色散统一绘制器。
class _LiquidDropletPainter extends CustomPainter {
  const _LiquidDropletPainter({
    required this.destinations,
    required this.tabWidth,
    required this.scrollValue,
    required this.pressProgress,
    required this.velocityFactor,
    required this.accentColor,
    required this.dark,
    required this.isLtr,
    required this.fontFamily,
    required this.textDirection,
  });

  final List<NavigationDestination> destinations;
  final double tabWidth;
  final double scrollValue;
  final double pressProgress;
  final double velocityFactor;
  final Color accentColor;
  final bool dark;
  final bool isLtr;
  final String? fontFamily;
  final TextDirection textDirection;

  static const List<Color> _chroma = <Color>[
    Color(0xFF7CFFEF),
    Color(0xFFB6FF6A),
    Color(0xFFFFF06A),
    Color(0xFFFF7AD9),
    Color(0xFF7AA7FF),
    Color(0xFF7CFFEF),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || tabWidth <= 0) return;
    final rect = Offset.zero & size;
    final radius = size.height / 2.0;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    // 1. 水滴内部反向平移 + 光学微放大（1.0 -> 1.14x）的激活态图标与标签：
    //    滑块滑过相邻两格时，裁切窗口自然显现「左半静音、右半点亮放大」的连续光学效果。
    final opticalScale = 1.0 + 0.14 * pressProgress;
    for (var i = 0; i < destinations.length; i++) {
      final deltaSlot = isLtr ? (i - scrollValue) : (scrollValue - i);
      if (deltaSlot.abs() > 1.35) continue;
      final itemCenterX = size.width / 2.0 + deltaSlot * tabWidth;
      final itemCenterY = size.height / 2.0;
      _paintActiveTab(
        canvas,
        destinations[i],
        Offset(itemCenterX, itemCenterY),
        opticalScale,
      );
    }

    // 2. 顶部凹陷真 InnerShadow（复刻 AppMarket InnerShadow.kt：radius = 8 * press, offsetY = 8 * press）。
    if (pressProgress > 0.01) {
      final shadowRadius = 8.0 * pressProgress;
      canvas.saveLayer(rect, Paint());
      canvas.clipRRect(rrect);
      canvas.drawRRect(
        rrect,
        Paint()..color = Colors.black.withValues(alpha: 0.16 * pressProgress),
      );
      canvas.save();
      canvas.translate(0.0, shadowRadius);
      canvas.drawRRect(
        rrect,
        Paint()
          ..blendMode = BlendMode.clear
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadowRadius * 0.5),
      );
      canvas.restore();
      canvas.restore();
    }

    // 3. 水滴双峰镜面高光环（仅按压/移动时亮起）。
    if (pressProgress > 0.01) {
      const rimStroke = 1.15;
      final rimRect = rect.deflate(rimStroke / 2.0);
      final rimRRect = RRect.fromRectAndRadius(
        rimRect,
        Radius.circular(math.max(0.0, radius - rimStroke / 2.0)),
      );
      final rimPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = rimStroke
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Colors.white.withValues(
              alpha: (dark ? 0.62 : 0.82) * pressProgress,
            ),
            Colors.white.withValues(alpha: 0.06 * pressProgress),
            Colors.white.withValues(
              alpha: (dark ? 0.28 : 0.42) * pressProgress,
            ),
          ],
          stops: const <double>[0.0, 0.48, 1.0],
        ).createShader(rect);
      canvas.drawRRect(rimRRect, rimPaint);

      // 4. 移动或按压时的极细腻边缘色散（静止态严格为 0）。
      final chromaAlpha =
          (0.35 * pressProgress + 0.35 * velocityFactor.clamp(0.0, 1.0)).clamp(
            0.0,
            0.55,
          );
      if (chromaAlpha > 0.02) {
        final chromaPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..shader = SweepGradient(
            colors: <Color>[
              for (final c in _chroma) c.withValues(alpha: chromaAlpha),
            ],
          ).createShader(rect);
        canvas.drawRRect(rimRRect, chromaPaint);
      }
    }
  }

  void _paintActiveTab(
    Canvas canvas,
    NavigationDestination dest,
    Offset center,
    double scale,
  ) {
    final iconWidget = dest.selectedIcon ?? dest.icon;
    final IconData? iconData = iconWidget is Icon ? iconWidget.icon : null;

    final labelPainter = TextPainter(
      text: TextSpan(
        text: dest.label,
        style: TextStyle(
          fontFamily: fontFamily,
          fontSize: 11,
          height: 14 / 11,
          fontWeight: FontWeight.w600,
          color: accentColor,
        ),
      ),
      textDirection: textDirection,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: math.max(0.0, tabWidth - 4.0));

    TextPainter? iconPainter;
    if (iconData != null) {
      iconPainter = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(iconData.codePoint),
          style: TextStyle(
            fontSize: 22,
            height: 1.0,
            fontFamily: iconData.fontFamily,
            package: iconData.fontPackage,
            color: accentColor,
          ),
        ),
        textDirection: textDirection,
      )..layout();
    }

    const gap = 1.0;
    final iconH = iconPainter?.height ?? 22.0;
    final totalH = iconH + gap + labelPainter.height;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (scale != 1.0) {
      canvas.scale(scale, scale);
    }
    final topY = -totalH / 2.0;
    if (iconPainter != null) {
      iconPainter.paint(canvas, Offset(-iconPainter.width / 2.0, topY));
    }
    labelPainter.paint(
      canvas,
      Offset(-labelPainter.width / 2.0, topY + iconH + gap),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidDropletPainter oldDelegate) =>
      oldDelegate.scrollValue != scrollValue ||
      oldDelegate.pressProgress != pressProgress ||
      oldDelegate.velocityFactor != velocityFactor ||
      oldDelegate.tabWidth != tabWidth ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.dark != dark ||
      oldDelegate.destinations != destinations;
}

/// 底栏外框双峰镜面高光描边（复刻 `indicatorSpecular` `-45°` 偏角）。
class DockRimHighlightPainter extends CustomPainter {
  const DockRimHighlightPainter({required this.radius, required this.dark});

  final double radius;
  final bool dark;

  static const double _strokeWidth = 1.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(_strokeWidth / 2),
      Radius.circular(radius),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: dark
            ? const <Color>[
                Color(0x66FFFFFF),
                Color(0x14FFFFFF),
                Color(0x38FFFFFF),
              ]
            : const <Color>[
                Color(0xB8FFFFFF),
                Color(0x24FFFFFF),
                Color(0x4DFFFFFF),
              ],
        stops: const <double>[0.0, 0.48, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant DockRimHighlightPainter oldDelegate) =>
      oldDelegate.radius != radius || oldDelegate.dark != dark;
}

/// 单自由度解析弹簧状态机（由外部单 `Ticker` 按帧推进，零额外 `AnimationController` 开销）。
class _Spring1D {
  _Spring1D({
    required this.description,
    required double initialValue,
    required this.tolerance,
  }) : _value = initialValue,
       _target = initialValue;

  final SpringDescription description;
  final Tolerance tolerance;

  double _value;
  double _velocity = 0.0;
  double _target;
  SpringSimulation? _simulation;
  double _simTime = 0.0;

  double get value => _value;
  double get target => _target;
  bool get isAnimating => _simulation != null;

  void snapTo(double next) {
    _value = next;
    _target = next;
    _velocity = 0.0;
    _simulation = null;
    _simTime = 0.0;
  }

  void animateTo(double next) {
    _target = next;
    if ((next - _value).abs() <= tolerance.distance &&
        _velocity.abs() <= tolerance.velocity) {
      snapTo(next);
      return;
    }
    _simulation = SpringSimulation(
      description,
      _value,
      next,
      _velocity,
      tolerance: tolerance,
    );
    _simTime = 0.0;
  }

  void step(double dtSec) {
    final sim = _simulation;
    if (sim == null) return;
    _simTime += dtSec;
    _value = sim.x(_simTime);
    _velocity = sim.dx(_simTime);
    if (sim.isDone(_simTime)) {
      _value = _target;
      _velocity = 0.0;
      _simulation = null;
      _simTime = 0.0;
    }
  }
}
