import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/enums.dart';
import '../../../services/market/security_search_source.dart';
import '../../components/form_fields.dart';

class HoldingIdentityFields extends StatefulWidget {
  const HoldingIdentityFields({
    super.key,
    required this.type,
    required this.symbol,
    required this.name,
    this.source,
  });

  final AssetType type;
  final TextEditingController symbol;
  final TextEditingController name;
  final SecuritySearchSource? source;

  @override
  State<HoldingIdentityFields> createState() => _HoldingIdentityFieldsState();
}

class _HoldingIdentityFieldsState extends State<HoldingIdentityFields> {
  SecuritySearchSource? _ownedSource;
  Timer? _timer;
  int _revision = 0;
  bool _autoFilled = false;
  String? _status;

  bool get _canIdentify =>
      widget.type == AssetType.stock ||
      widget.type == AssetType.etf ||
      widget.type == AssetType.mutualFund;

  @override
  void didUpdateWidget(HoldingIdentityFields oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.type != widget.type) _scheduleLookup();
  }

  void _scheduleLookup() {
    _timer?.cancel();
    final revision = ++_revision;
    if (_autoFilled) widget.name.clear();
    _autoFilled = false;
    _status = null;
    final code = widget.symbol.text.trim();
    if (!_canIdentify ||
        widget.name.text.trim().isNotEmpty ||
        !RegExp(r'^(sh|sz|bj)?\d{6}$', caseSensitive: false).hasMatch(code)) {
      return;
    }
    final type = widget.type;
    _status = '正在识别名称…';
    _timer = Timer(const Duration(milliseconds: 350), () async {
      String? name;
      try {
        final source =
            widget.source ?? (_ownedSource ??= SecuritySearchSource());
        name = await source.holdingName(type, code);
      } catch (_) {
        // The name remains editable when the catalog is unavailable.
      }
      if (!mounted || revision != _revision) return;
      setState(() {
        if (name == null) {
          _status = '未能识别名称，请手动填写';
        } else {
          widget.name.text = name;
          _autoFilled = true;
          _status = null;
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ownedSource?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.type;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!type.isAmountBased && type != AssetType.liability) ...[
          TerminalTextField(
            controller: widget.symbol,
            label: '行情代码（选填）',
            hint: switch (type) {
              AssetType.stock || AssetType.etf => '如 510880 / 159915（自动识别沪/深）',
              AssetType.mutualFund => '如 110022；场内 6 位代码自动改为实时行情',
              AssetType.gold => 'AU99.99（自动金价）',
              AssetType.crypto => '如 bitcoin',
              AssetType.futures => '选填：合约或产品代码（无实时行情，按手动净值）',
              AssetType.bond => '选填：如 019742（国债）或基金代码，留空按手动净值',
              AssetType.bankWealth => '填外汇代码如 USD 可自动汇率联动，留空手动净值',
              _ => '选填：仅作记录，按手动净值',
            },
            onChanged: (_) => setState(_scheduleLookup),
          ),
          const SizedBox(height: 12),
        ],
        TerminalTextField(
          controller: widget.name,
          label: '名称',
          hint: _canIdentify ? '可按代码识别，也可手动填写' : null,
          onChanged: (_) {
            _timer?.cancel();
            _revision++;
            _autoFilled = false;
            if (_status != null) setState(() => _status = null);
          },
        ),
        if (_status != null)
          Semantics(
            liveRegion: true,
            child: Text(_status!, style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }
}
