import '../core/enums.dart';
import '../data/database.dart';

/// Input for one item in a Solution A batch balance calibration.
class BalanceCalibrationInput {
  const BalanceCalibrationInput({
    required this.holdingId,
    required this.newBalance,
    this.isOperating,
    this.occurredAt,
    this.note,
  });

  final int holdingId;
  final double newBalance;

  /// Optional explicit override for operating vs yield-bearing semantics:
  /// - `true` (operating cash / credit card): balance change moves principal
  ///   1:1 so daily spending/salary/repayment never creates fake investment P/L.
  /// - `false` (yield-bearing liquid wealth / deposit): principal stays fixed
  ///   so balance change is recognized as interest/yield.
  /// - `null`: resolved automatically from `AccountRow.isOperating` or the
  ///   holding's [AssetType].
  final bool? isOperating;
  final DateTime? occurredAt;
  final String? note;
}

/// Outcome of a single calibrated holding inside [BalanceCalibrationResult].
class CalibratedHoldingItem {
  const CalibratedHoldingItem({
    required this.holdingId,
    required this.transactionId,
    required this.previousBalance,
    required this.newBalance,
    required this.balanceDelta,
    required this.costDelta,
    required this.isOperating,
  });

  final int holdingId;
  final int transactionId;
  final double previousBalance;
  final double newBalance;
  final double balanceDelta;
  final double costDelta;
  final bool isOperating;
}

/// Result of a batch balance calibration run.
class BalanceCalibrationResult {
  const BalanceCalibrationResult({
    required this.ok,
    this.items = const [],
    this.skipped = 0,
    this.message,
  });

  final bool ok;
  final List<CalibratedHoldingItem> items;
  final int skipped;
  final String? message;

  int get calibratedCount => items.length;

  static BalanceCalibrationResult fail(String message) =>
      BalanceCalibrationResult(ok: false, message: message);
}

/// Resolves whether [holding] behaves as a daily operating account (where
/// untracked balance changes shift principal 1:1 -> zero investment P/L) or a
/// yield-bearing cash/wealth product (where balance delta counts as yield).
bool isOperatingHolding(
  HoldingRow holding, {
  AccountRow? account,
  bool? override,
}) {
  if (override != null) return override;
  final type = AssetType.fromStorage(holding.assetType);
  if (type == AssetType.liability) return true;
  if (account?.isOperating != null) return account!.isOperating!;
  return type == AssetType.cash;
}
