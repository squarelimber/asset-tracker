import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/formats.dart';
import '../tokens.dart';

/// Prestige bank-card balance-sheet hero panel.
///
/// Renders a multi-stop metallic gradient tailored to all 5 [AppColorPreset]
/// palettes with a subtle animated light sweep on live devices (paused in
/// widget tests and when reduced-motion is enabled so `pumpAndSettle` never
/// hangs). Keeps the original compact bank-card proportions and places only
/// the Material visibility toggle inside the card header.
class AssetOverviewCard extends StatefulWidget {
  const AssetOverviewCard({
    super.key,
    required this.totalAssets,
    required this.totalLiabilities,
    required this.netWorth,
    required this.todayProfit,
    this.todayPct,
    this.todayLabel = '今日盈亏',
    this.todaySource,
    this.hidden = false,
    this.onToggleHidden,
    this.onOpenEarnings,
    this.onOpenTodayDetail,
  });

  final double totalAssets;
  final double totalLiabilities;
  final double netWorth;
  final double? todayProfit;
  final double? todayPct;
  final String todayLabel;
  final String? todaySource;
  final bool hidden;
  final VoidCallback? onToggleHidden;
  final VoidCallback? onOpenEarnings;
  final VoidCallback? onOpenTodayDetail;

  @override
  State<AssetOverviewCard> createState() => _AssetOverviewCardState();
}

class _AssetOverviewCardState extends State<AssetOverviewCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  bool get _allowLiveAnimation =>
      WidgetsBinding.instance is WidgetsFlutterBinding;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    );
    if (_allowLiveAnimation) {
      _controller.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disable =
        !_allowLiveAnimation || MediaQuery.disableAnimationsOf(context);
    if (disable && _controller.isAnimating) {
      _controller.stop();
    } else if (!disable && !_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  VoidCallback? get _todayAction =>
      widget.onOpenTodayDetail ?? widget.onOpenEarnings;

  String _amount(double value) =>
      widget.hidden ? Formats.masked() : Formats.amount(value);

  Color _profitColor(AppPalette palette) => widget.todayProfit == null
      ? palette.cardText3
      : (widget.todayProfit! == 0
            ? palette.cardText2
            : (widget.todayProfit! > 0 ? palette.cardUp : palette.cardDown));

  String get _profit => widget.todayProfit == null
      ? '--'
      : widget.hidden
      ? Formats.masked()
      : '${widget.todayProfit! >= 0 ? '+' : ''}${Formats.amount(widget.todayProfit!)}';

  String? get _percentage => widget.todayPct == null
      ? null
      : '${widget.todayPct! >= 0 ? '+' : ''}${Formats.pct(widget.todayPct!)}';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        // Smooth ease-in-out metallic glint sweep during the first 62% of the
        // cycle, followed by a calm resting pause so it feels machined & luxe.
        final phase = _controller.value;
        final sweepProgress = phase < 0.62
            ? Curves.easeInOutCubic.transform(phase / 0.62)
            : 1.0;
        final isSweeping = phase < 0.62;
        final breathe = 0.5 + 0.5 * math.sin(phase * 2 * math.pi);
        return Container(
          constraints: const BoxConstraints(minHeight: 214),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.cardBorder, width: 1),
            gradient: LinearGradient(
              begin: const Alignment(-1.0, -0.9),
              end: const Alignment(1.0, 1.0),
              colors: [palette.cardBg1, palette.cardBg2, palette.cardBg3],
              stops: const [0.0, 0.46, 1.0],
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _BankCardAuraPainter(
                        accent: palette.cardAccent,
                        sweepProgress: sweepProgress,
                        isSweeping: isSweeping,
                        breathe: breathe,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 16, 18),
                  child: child,
                ),
              ],
            ),
          ),
        );
      },
      child: _cardContent(palette),
    );
  }

  Widget _cardContent(AppPalette palette) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          _MicroChip(borderColor: palette.cardBorder),
          const SizedBox(width: 8),
          Text('净资产', style: palette.label(size: 12, color: palette.cardText2)),
          const SizedBox(width: 6),
          Text(
            'CNY',
            style: palette.mono(
              size: 10,
              color: palette.cardAccent,
              weight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          if (widget.onToggleHidden != null) _privacyButton(palette),
        ],
      ),
      const SizedBox(height: 6),
      _number(palette, _amount(widget.netWorth), size: 28, color: palette.cardText1),
      const SizedBox(height: 10),
      _earningsAction(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _metricLabel(
                  palette,
                  widget.todayLabel,
                  opensDetails: _todayAction != null,
                ),
                const SizedBox(width: T.s2),
                Flexible(
                  child: _number(
                    palette,
                    _profit,
                    size: 14,
                    color: _profitColor(palette),
                  ),
                ),
                if (_percentage != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    _percentage!,
                    style: palette.mono(size: 11, color: _profitColor(palette)),
                  ),
                ],
              ],
            ),
            if (widget.todaySource case final source?)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  source,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: palette.label(size: 10, color: palette.cardText3),
                ),
              ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Divider(height: 1, color: palette.cardDivider),
      ),
      Row(
        children: [
          Expanded(
            child: _metric(
              palette,
              '总资产',
              _amount(widget.totalAssets),
              size: 16,
              color: palette.cardText1,
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: _metric(
              palette,
              '总负债',
              _amount(widget.totalLiabilities),
              size: 16,
              color: palette.cardText2,
            ),
          ),
        ],
      ),
    ],
  );

  Widget _privacyButton(AppPalette palette) => IconButton(
    tooltip: widget.hidden ? '显示金额' : '隐藏金额',
    isSelected: widget.hidden,
    color: palette.cardText2,
    onPressed: widget.onToggleHidden,
    visualDensity: VisualDensity.compact,
    icon: const Icon(Icons.visibility_outlined, size: 18),
    selectedIcon: const Icon(Icons.visibility_off_outlined, size: 18),
  );

  Widget _earningsAction(Widget child) => _todayAction == null
      ? child
      : Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: _todayAction,
            borderRadius: BorderRadius.circular(T.rInput),
            child: Tooltip(
              message: widget.onOpenTodayDetail == null
                  ? '查看收益日历'
                  : '查看今日走势与收益明细',
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: child,
              ),
            ),
          ),
        );

  Widget _number(
    AppPalette palette,
    String text, {
    required double size,
    Color? color,
  }) => SizedBox(
    height: size + 8,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        style: palette.mono(
          size: size,
          color: color ?? palette.cardText1,
          weight: FontWeight.w700,
        ),
      ),
    ),
  );

  Widget _metricLabel(
    AppPalette palette,
    String label, {
    bool opensDetails = false,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: palette.label(size: 11, color: palette.cardText2)),
      if (opensDetails) ...[
        const SizedBox(width: 2),
        Icon(Icons.chevron_right, size: 14, color: palette.cardText3),
      ],
    ],
  );

  Widget _metric(
    AppPalette palette,
    String label,
    String value, {
    double size = 18,
    Color? color,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: palette.label(size: 11, color: palette.cardText3)),
      const SizedBox(height: 3),
      _number(palette, value, size: size, color: color),
    ],
  );
}

class _MicroChip extends StatelessWidget {
  const _MicroChip({required this.borderColor});
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 14,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(2.5),
        border: Border.all(color: borderColor, width: 1),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.24),
            Colors.white.withValues(alpha: 0.04),
          ],
        ),
      ),
      child: Center(
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            border: Border.symmetric(
              vertical: BorderSide(color: borderColor, width: 0.8),
            ),
          ),
        ),
      ),
    );
  }
}

class _BankCardAuraPainter extends CustomPainter {
  const _BankCardAuraPainter({
    required this.accent,
    required this.sweepProgress,
    required this.isSweeping,
    required this.breathe,
  });

  final Color accent;
  final double sweepProgress;
  final bool isSweeping;
  final double breathe;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // 1. Subtle brushed-metal top-right ambient sheen (soft, wide, never blobby).
    final cornerCenter = Offset(size.width * 0.88, size.height * 0.08);
    final cornerPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          accent.withValues(alpha: 0.14 + 0.04 * breathe),
          accent.withValues(alpha: 0.04),
          accent.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(
        Rect.fromCircle(center: cornerCenter, radius: size.width * 0.68),
      );
    canvas.drawRect(rect, cornerPaint);

    // 2. Micro brushed-metal diagonal sheen texture (ultra-fine horizontal/angled grain).
    final grainPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.022)
      ..strokeWidth = 0.7;
    const step = 6.0;
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y - 14), grainPaint);
    }

    // 3. Seamless tilted specular metallic glint sweeping smoothly across the full rect
    //    (zero hard polygon edges: gradient itself runs perpendicular to the tilted beam).
    if (isSweeping) {
      // Sweep center travels from -1.4 to +2.4 in normalized alignment space.
      final offset = -1.4 + sweepProgress * 3.8;
      // Soft edge fade near start/end so appearance & exit are silky smooth.
      final envelope = math.sin(sweepProgress * math.pi).clamp(0.0, 1.0);
      final sheenPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment(offset - 0.65, -1.0),
          end: Alignment(offset + 0.65, 0.65),
          colors: [
            Colors.white.withValues(alpha: 0.0),
            accent.withValues(alpha: 0.06 * envelope),
            Colors.white.withValues(alpha: 0.16 * envelope),
            accent.withValues(alpha: 0.07 * envelope),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.36, 0.50, 0.64, 1.0],
        ).createShader(rect);
      canvas.drawRect(rect, sheenPaint);
    }

    // 4. Machined metallic top-left specular bevel rim.
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: 0.24),
          accent.withValues(alpha: 0.10),
          Colors.white.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.38, 1.0],
      ).createShader(rect);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(0.5), const Radius.circular(11)),
      rimPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _BankCardAuraPainter old) =>
      old.accent != accent ||
      old.isSweeping != isSweeping ||
      (old.sweepProgress - sweepProgress).abs() > 0.004 ||
      (old.breathe - breathe).abs() > 0.01;
}
