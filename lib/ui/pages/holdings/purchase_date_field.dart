import 'package:flutter/material.dart';

import '../../../core/formats.dart';
import '../../components/form_fields.dart';

/// A purchase date input with two linked entry modes:
/// - calendar picker (absolute date)
/// - holding days (relative: today - N days)
/// Editing either updates the other automatically.
class PurchaseDateField extends StatefulWidget {
  const PurchaseDateField({
    super.key,
    required this.value,
    this.label = '买入日期',
    this.daysLabel = '持有天数（选填，与日期二选一）',
    this.daysHint = '如 400 = 400 天前买入',
  });

  final ValueNotifier<DateTime?> value;
  final String label;
  final String daysLabel;
  final String daysHint;

  @override
  State<PurchaseDateField> createState() => _PurchaseDateFieldState();
}

class _PurchaseDateFieldState extends State<PurchaseDateField> {
  late final TextEditingController _daysCtrl;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _daysCtrl = TextEditingController(
      text: _daysOf(widget.value.value),
    );
    widget.value.addListener(_onDateChanged);
  }

  @override
  void dispose() {
    widget.value.removeListener(_onDateChanged);
    _daysCtrl.dispose();
    super.dispose();
  }

  String _daysOf(DateTime? date) {
    if (date == null) return '';
    final days = DateTime.now().difference(date).inDays;
    return days <= 0 ? '0' : '$days';
  }

  void _onDateChanged() {
    if (_syncing) return;
    _syncing = true;
    _daysCtrl.text = _daysOf(widget.value.value);
    _syncing = false;
  }

  Future<void> _pickDate() async {
    final firstDate = DateTime(2000);
    final now = DateTime.now();
    final lastDate = DateTime(now.year, now.month, now.day);
    final raw = widget.value.value ?? lastDate;
    final rawDay = DateTime(raw.year, raw.month, raw.day);
    final initialDate = rawDay.isBefore(firstDate)
        ? firstDate
        : (rawDay.isAfter(lastDate) ? lastDate : rawDay);
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked != null) {
      _syncing = true;
      widget.value.value = picked;
      _daysCtrl.text = _daysOf(picked);
      _syncing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ValueListenableBuilder<DateTime?>(
          valueListenable: widget.value,
          builder: (context, value, _) => InkWell(
            onTap: _pickDate,
            child: InputDecorator(
              decoration: terminalDecoration(widget.label),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today_outlined, size: 16),
                  const SizedBox(width: 8),
                  Text(value == null ? '未设置' : Formats.date(value)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TerminalTextField(
          controller: _daysCtrl,
          label: widget.daysLabel,
          hint: widget.daysHint,
          keyboardType: const TextInputType.numberWithOptions(decimal: false),
          onChanged: (text) {
            final days = int.tryParse(text.trim());
            if (days == null || days < 0) return;
            _syncing = true;
            widget.value.value = DateTime.now().subtract(Duration(days: days));
            _syncing = false;
          },
        ),
      ],
    );
  }
}
