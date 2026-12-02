import 'package:flutter/material.dart';

import '../tokens.dart';

/// Calendar heatmap cell. [label] null/empty renders a pure color dot.
class HeatCell extends StatelessWidget {
  const HeatCell({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    this.label,
    this.child,
    this.labelSize = 10,
    this.onTap,
    this.width,
    this.height = 34,
    this.borderColor,
  });

  final double value;
  final double min;
  final double max;
  final String? label;

  /// Custom content (e.g. day number + profit); overrides [label].
  final Widget? child;
  final double labelSize;
  final VoidCallback? onTap;
  final double? width;
  final double height;

  /// Highlight border (e.g. the selected calendar day).
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final cell = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: context.palette.heat(value, min, max),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: borderColor ?? context.palette.borderSoft,
          width: borderColor == null ? 1 : 2,
        ),
      ),
      alignment: Alignment.center,
      child:
          child ??
          (label == null || label!.isEmpty
              ? null
              : Text(
                  label!,
                  style: context.palette.mono(
                    size: labelSize,
                    color: value == 0 ? context.palette.text2 : context.palette.text1,
                    weight: FontWeight.w600,
                  ),
                )),
    );
    if (onTap == null) return cell;
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: onTap,
      child: cell,
    );
  }
}
