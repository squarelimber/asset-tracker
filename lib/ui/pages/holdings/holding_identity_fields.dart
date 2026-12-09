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

  bool get _canIdentify => switch (widget.type) {
    AssetType.stock ||
    AssetType.etf ||
    AssetType.mutualFund ||
    AssetType.bond ||
    AssetType.gold ||
    AssetType.bankWealth ||
    AssetType.crypto => true,
    _ => false,
  };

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
        !canRecognizeHoldingCode(widget.type, code)) {
      return;
    }
    final type = widget.type;
    _status = '正在识别名称…';
    _timer = Timer(const Duration(milliseconds: 350), () async {
      await _runLookup(type: type, code: code, revision: revision);
    });
  }

  Future<void> _lookupOnDemand() async {
    final code = widget.symbol.text.trim();
    if (!_canIdentify || !canRecognizeHoldingCode(widget.type, code)) return;
    _timer?.cancel();
    final revision = ++_revision;
    final type = widget.type;
    setState(() => _status = '正在识别名称…');
    await _runLookup(type: type, code: code, revision: revision);
  }

  Future<void> _runLookup({
    required AssetType type,
    required String code,
    required int revision,
  }) async {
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
    final canLookupNow =
        _canIdentify &&
        canRecognizeHoldingCode(type, widget.symbol.text) &&
        widget.name.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!type.isAmountBased && type != AssetType.liability) ...[
          TerminalTextField(
            controller: widget.symbol,
            label: '行情代码（选填）',
            hint: switch (type) {
              AssetType.stock || AssetType.etf =>
                '如 510880 / 159915 / hk00700 / usAAPL',
              AssetType.mutualFund => '如 110022；场内 6 位代码自动改为实时行情',
              AssetType.gold => 'AU99.99（自动金价）',
              AssetType.crypto => '如 bitcoin',
              AssetType.futures => '选填：合约或产品代码（无实时行情，按手动净值）',
              AssetType.bond => '选填：如 019742（国债）或基金代码，留空按手动净值',
              AssetType.bankWealth => '填外汇代码如 USD 可自动汇率联动，留空手动净值',
              _ => '选填：仅作记录，按手动净值',
            },
            suffixIcon: canLookupNow
                ? IconButton(
                    tooltip: '按代码识别产品名',
                    icon: const Icon(Icons.auto_awesome, size: 18),
                    onPressed: _lookupOnDemand,
                  )
                : null,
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
            setState(() => _status = null);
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

/// Symbol input with automatic product-name recognition for the edit dialog:
/// - auto-fills [name] when empty (or previously auto-filled);
/// - shows a one-tap suggestion chip when [name] already has a custom value
///   and the user changes the code or taps the lookup icon.
class HoldingSymbolLookupField extends StatefulWidget {
  const HoldingSymbolLookupField({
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
  State<HoldingSymbolLookupField> createState() =>
      _HoldingSymbolLookupFieldState();
}

class _HoldingSymbolLookupFieldState extends State<HoldingSymbolLookupField> {
  SecuritySearchSource? _ownedSource;
  Timer? _timer;
  int _revision = 0;
  bool _autoFilled = false;
  String? _status;
  String? _suggestion;

  @override
  void initState() {
    super.initState();
    widget.name.addListener(_onNameEdited);
  }

  @override
  void didUpdateWidget(HoldingSymbolLookupField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name) {
      oldWidget.name.removeListener(_onNameEdited);
      widget.name.addListener(_onNameEdited);
    }
    if (oldWidget.type != widget.type) {
      _suggestion = null;
      _status = null;
    }
  }

  void _onNameEdited() {
    if (_suggestion != null && widget.name.text.trim() == _suggestion) {
      setState(() => _suggestion = null);
    }
  }

  void _scheduleLookup() {
    _timer?.cancel();
    final revision = ++_revision;
    _status = null;
    _suggestion = null;
    final code = widget.symbol.text.trim();
    if (!canRecognizeHoldingCode(widget.type, code)) return;
    final type = widget.type;
    _status = '正在识别名称…';
    _timer = Timer(const Duration(milliseconds: 350), () async {
      await _runLookup(type: type, code: code, revision: revision);
    });
  }

  Future<void> _lookupOnDemand() async {
    final code = widget.symbol.text.trim();
    if (!canRecognizeHoldingCode(widget.type, code)) return;
    _timer?.cancel();
    final revision = ++_revision;
    final type = widget.type;
    setState(() {
      _status = '正在识别名称…';
      _suggestion = null;
    });
    await _runLookup(type: type, code: code, revision: revision);
  }

  Future<void> _runLookup({
    required AssetType type,
    required String code,
    required int revision,
  }) async {
    String? found;
    try {
      final source =
          widget.source ?? (_ownedSource ??= SecuritySearchSource());
      found = await source.holdingName(type, code);
    } catch (_) {
      // Ignore catalog failure; name remains manually editable.
    }
    if (!mounted || revision != _revision) return;
    setState(() {
      if (found == null) {
        _status = '未能识别名称，请手动填写';
        _suggestion = null;
      } else if (widget.name.text.trim().isEmpty || _autoFilled) {
        widget.name.text = found;
        _autoFilled = true;
        _status = null;
        _suggestion = null;
      } else if (found == widget.name.text.trim()) {
        _status = null;
        _suggestion = null;
      } else {
        _status = null;
        _suggestion = found;
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.name.removeListener(_onNameEdited);
    _ownedSource?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canLookup = canRecognizeHoldingCode(widget.type, widget.symbol.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TerminalTextField(
          controller: widget.symbol,
          label: '行情代码',
          hint: '如 sh600519 / 110022 / hk00700 / usAAPL / AU99.99 / USD',
          suffixIcon: canLookup
              ? IconButton(
                  tooltip: '按代码识别产品名',
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  onPressed: _lookupOnDemand,
                )
              : null,
          onChanged: (_) => setState(_scheduleLookup),
        ),
        if (_suggestion != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ActionChip(
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.auto_awesome, size: 15),
              label: Text('识别到「$_suggestion」· 点击填入'),
              onPressed: () {
                final next = _suggestion!;
                setState(() {
                  widget.name.text = next;
                  _autoFilled = true;
                  _suggestion = null;
                  _status = null;
                });
              },
            ),
          )
        else if (_status != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _status!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
      ],
    );
  }
}
