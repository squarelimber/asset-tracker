import 'package:flutter/material.dart';

import '../../core/responsive.dart';
import '../tokens.dart';

/// Keyboard-focusable chart control, with a full touch target on phones.
class TerminalChoice extends StatelessWidget {
  const TerminalChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.compact = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: TextButton(
      onPressed: onPressed,
      style:
          TextButton.styleFrom(
            minimumSize: compact
                ? const Size(34, 28)
                : Size(44, Responsive.isPhone(context) ? 44 : 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 10),
            foregroundColor: selected
                ? context.palette.text1
                : context.palette.text2,
            backgroundColor: selected
                ? (compact ? context.palette.surface : context.palette.surface2)
                : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(T.rInput),
            ),
            textStyle: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ).copyWith(
            overlayColor: Theme.of(context).textButtonTheme.style?.overlayColor,
            side: WidgetStateBorderSide.fromMap({
              WidgetState.focused: BorderSide(color: context.palette.accent),
              WidgetState.any: selected
                  ? BorderSide(
                      color: compact
                          ? context.palette.borderSoft
                          : context.palette.border,
                    )
                  : BorderSide.none,
            }),
          ),
      child: Text(label),
    ),
  );
}
