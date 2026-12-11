import 'package:flutter/material.dart';

import '../tokens.dart';

/// Shared modern dialog container matching the redesigned Add Holding modal:
/// - Rounded card surface with subtle 1px border (no heavy AlertDialog chrome)
/// - Colored 34×34 icon badge header with title, optional subtitle, and close `✕`
/// - Keyboard-safe max height so header and action footer stay anchored
/// - Scrollable body area (or custom flexible body when [scrollableBody] is false)
class ModernDialog extends StatelessWidget {
  const ModernDialog({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.subtitle,
    this.onClose,
    this.closeDisabled = false,
    this.maxWidth = 480,
    this.scrollableBody = true,
    this.contentPadding = const EdgeInsets.fromLTRB(16, 14, 16, 14),
    required this.body,
    required this.actions,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final VoidCallback? onClose;
  final bool closeDisabled;
  final double maxWidth;
  final bool scrollableBody;
  final EdgeInsetsGeometry contentPadding;
  final Widget body;
  final List<Widget> actions;

  static double maxDialogHeight(BuildContext context) {
    final view = MediaQuery.viewInsetsOf(context);
    final available = MediaQuery.sizeOf(context).height - view.vertical - 40.0;
    return available.clamp(240.0, double.infinity);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final maxH = maxDialogHeight(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxH),
        child: Material(
          color: palette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(T.rCard + 4),
            side: BorderSide(color: palette.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: iconColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(T.rCard),
                      ),
                      child: Icon(icon, size: 18, color: iconColor),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: palette.text1,
                            ),
                          ),
                          if (subtitle != null && subtitle!.isNotEmpty) ...[
                            const SizedBox(height: 1),
                            Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: palette.label(
                                size: 11,
                                color: palette.text3,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: closeDisabled
                          ? null
                          : (onClose ?? () => Navigator.pop(context)),
                      icon: Icon(
                        Icons.close,
                        size: 18,
                        color: palette.text3,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.borderSoft),
              Flexible(
                child: scrollableBody
                    ? SingleChildScrollView(
                        padding: contentPadding,
                        child: body,
                      )
                    : Padding(padding: contentPadding, child: body),
              ),
              Divider(height: 1, color: palette.borderSoft),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    for (var i = 0; i < actions.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      actions[i],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Grouped field container used inside [ModernDialog] forms.
class DialogSectionCard extends StatelessWidget {
  const DialogSectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: palette.surface2.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: palette.borderSoft),
      ),
      child: child,
    );
  }
}

/// Borderless collapsible card for optional/advanced fields in [ModernDialog].
class DialogCollapsibleCard extends StatelessWidget {
  const DialogCollapsibleCard({
    super.key,
    required this.title,
    this.subtitle,
    this.initiallyExpanded = false,
    required this.children,
  });

  final String title;
  final Widget? subtitle;
  final bool initiallyExpanded;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface2.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: palette.borderSoft),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          title: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: palette.text1,
            ),
          ),
          subtitle: subtitle,
          children: children,
        ),
      ),
    );
  }
}
