import 'package:flutter/material.dart';

import '../../core/formats.dart';
import '../tokens.dart';

/// Balance-sheet panel. Amounts share a baseline and never wrap across lines.
class AssetOverviewCard extends StatelessWidget {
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

  VoidCallback? get _todayAction => onOpenTodayDetail ?? onOpenEarnings;

  String _amount(double value) =>
      hidden ? Formats.masked() : Formats.amount(value);
  Color _profitColor(AppPalette palette) =>
      todayProfit == null ? palette.text3 : palette.changeColor(todayProfit!);
  String get _profit => todayProfit == null
      ? '--'
      : hidden
      ? Formats.masked()
      : '${todayProfit! >= 0 ? '+' : ''}${Formats.amount(todayProfit!)}';
  String? get _percentage => todayPct == null
      ? null
      : '${todayPct! >= 0 ? '+' : ''}${Formats.pct(todayPct!)}';

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: palette.overviewGradient,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: palette.border),
      ),
      child: wide ? _desktop(palette) : _compact(palette),
    );
  }

  Widget _desktop(AppPalette palette) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const Text(
            '资产总览',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: T.s3),
          Text('CNY', style: palette.mono(size: 11, color: palette.text2)),
          const Spacer(),
          if (onOpenEarnings != null)
            TextButton.icon(
              onPressed: onOpenEarnings,
              icon: const Icon(Icons.calendar_month_outlined, size: 16),
              label: const Text('收益日历'),
            ),
          if (onToggleHidden != null) _privacyButton(),
        ],
      ),
      const SizedBox(height: 20),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 3,
              child: _metric(palette, '净资产', _amount(netWorth), size: 28),
            ),
            _divider(palette.borderSoft),
            Expanded(
              flex: 2,
              child: _earningsAction(
                _metric(
                  palette,
                  todayLabel,
                  _profit,
                  color: _profitColor(palette),
                  detail: _percentage,
                  source: todaySource,
                  opensDetails: _todayAction != null,
                ),
              ),
            ),
            _divider(palette.borderSoft),
            Expanded(
              flex: 2,
              child: _metric(palette, '总资产', _amount(totalAssets)),
            ),
            _divider(palette.borderSoft),
            Expanded(
              flex: 2,
              child: _metric(
                palette,
                '总负债',
                _amount(totalLiabilities),
                color: palette.text2,
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _compact(AppPalette palette) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text('净资产', style: palette.label(size: 12)),
          const SizedBox(width: 8),
          Text('CNY', style: palette.mono(size: 10, color: palette.text2)),
          const Spacer(),
          if (onOpenEarnings != null)
            IconButton(
              tooltip: '收益日历',
              onPressed: onOpenEarnings,
              icon: const Icon(Icons.calendar_month_outlined, size: 18),
            ),
          if (onToggleHidden != null) _privacyButton(),
        ],
      ),
      _number(palette, _amount(netWorth), size: 28),
      const SizedBox(height: 14),
      _earningsAction(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _metricLabel(
                  palette,
                  todayLabel,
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
            if (todaySource case final source?)
              Padding(
                padding: const EdgeInsets.only(top: T.s1),
                child: Text(source, style: palette.label(color: palette.text3)),
              ),
          ],
        ),
      ),
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Divider(height: 1),
      ),
      Row(
        children: [
          Expanded(
            child: _metric(palette, '总资产', _amount(totalAssets), size: 16),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: _metric(
              palette,
              '总负债',
              _amount(totalLiabilities),
              size: 16,
              color: palette.text2,
            ),
          ),
        ],
      ),
    ],
  );

  Widget _privacyButton() => IconButton(
    tooltip: hidden ? '显示金额' : '隐藏金额',
    isSelected: hidden,
    onPressed: onToggleHidden,
    icon: const Icon(Icons.visibility_outlined, size: 18),
    selectedIcon: const Icon(Icons.visibility_off_outlined, size: 18),
  );

  Widget _divider(Color color) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: VerticalDivider(width: 1, color: color),
  );

  Widget _earningsAction(Widget child) => _todayAction == null
      ? child
      : Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: _todayAction,
            borderRadius: BorderRadius.circular(T.rInput),
            child: Tooltip(
              message: onOpenTodayDetail == null ? '查看收益日历' : '查看今日走势与收益明细',
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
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
        style: palette.mono(size: size, weight: FontWeight.w500, color: color),
      ),
    ),
  );

  Widget _metric(
    AppPalette palette,
    String label,
    String value, {
    double size = 22,
    Color? color,
    String? detail,
    String? source,
    bool opensDetails = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _metricLabel(palette, label, opensDetails: opensDetails),
      const SizedBox(height: 8),
      _number(palette, value, size: size, color: color),
      if (detail != null) ...[
        const SizedBox(height: 4),
        Text(detail, style: palette.mono(size: 11, color: color)),
      ],
      if (source != null)
        Text(source, style: palette.label(color: palette.text3)),
    ],
  );

  Widget _metricLabel(
    AppPalette palette,
    String label, {
    required bool opensDetails,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: palette.label()),
      if (opensDetails)
        Icon(Icons.chevron_right, color: palette.text2, size: 14),
    ],
  );
}
