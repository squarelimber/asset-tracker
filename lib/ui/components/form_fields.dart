import 'package:flutter/material.dart';

import '../tokens.dart';

InputDecoration terminalDecoration(
  String label, {
  String? hint,
  Widget? suffix,
  Widget? suffixIcon,
}) => InputDecoration(
  labelText: label,
  hintText: hint,
  suffix: suffix,
  suffixIcon: suffixIcon,
);

class TerminalTextField extends StatelessWidget {
  const TerminalTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.keyboardType,
    this.suffix,
    this.suffixIcon,
    this.onChanged,
    this.obscureText = false,
    this.maxLines = 1,
    this.enabled = true,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final TextInputType? keyboardType;
  final Widget? suffix;
  final Widget? suffixIcon;
  final ValueChanged<String>? onChanged;
  final bool obscureText;
  final int maxLines;
  final bool enabled;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscureText,
      maxLines: maxLines,
      keyboardType: keyboardType,
      onChanged: onChanged,
      enabled: enabled,
      autofocus: autofocus,
      style: context.palette.mono(),
      decoration: terminalDecoration(
        label,
        hint: hint,
        suffix: suffix,
        suffixIcon: suffixIcon,
      ),
    );
  }
}
