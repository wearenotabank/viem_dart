import '../../client/client.dart';
import '../../client/fee_history.dart';
import '../../errors/address_error.dart';
import '../../errors/node_error.dart';
import '../../errors/transaction_error.dart';
import '../../errors/wrap_error.dart';
import '../../utils/hex.dart';
import '../assert_request.dart';
import '../block_param.dart';
import '../state_override.dart';
import 'public_actions.dart'; // for PublicClient.getBlock(), used by estimateFeesPerGas

/// A fallback priority fee used by [GasActions.estimateFeesPerGas] when the
/// node doesn't support `eth_maxPriorityFeePerGas` (1.5 gwei, matching
/// viem's own default).
final BigInt _fallbackMaxPriorityFeePerGas = BigInt.from(1500000000);

/// Gas-price and fee-estimation actions available on every [PublicClient].
extension GasActions on PublicClient {
  /// The node's current gas price (`eth_gasPrice`) — the legacy,
  /// pre-EIP-1559 fee model.
  Future<BigInt> getGasPrice() async {
    final result = await rpc.request('eth_gasPrice');
    return hexToBigInt(result as String);
  }

  /// Estimates the gas a transaction would use (`eth_estimateGas`), without
  /// submitting it.
  ///
  /// [stateOverride] runs the estimate against temporarily modified account
  /// state (see [AccountStateOverride]), sent as the third `eth_estimateGas`
  /// parameter like viem's `estimateGas({ stateOverride })`.
  ///
  /// An empty [to] is no `to` and is left out of the request, as viem's
  /// `estimateGas` does (only `call` sends `to: ''`).
  ///
  /// A failure of the request is thrown as an [EstimateGasExecutionError]
  /// (viem's `getEstimateGasError`) whose `cause` is an
  /// [ExecutionRevertedError] when the node reports a revert, and the
  /// original error otherwise. An invalid address ([InvalidAddressError]) and
  /// a bad state override are thrown first, unwrapped (viem wraps them).
  Future<BigInt> estimateGas({
    String? from,
    String? to,
    String? data,
    BigInt? value,
    BigInt? blockNumber,
    String blockTag = 'latest',
    List<AccountStateOverride>? stateOverride,
  }) async {
    assertRequestAddresses(from: from, to: to);
    final txObject = <String, Object?>{
      'from': ?from,
      'to': ?(to == null || to.isEmpty ? null : to),
      'data': ?data,
      if (value != null) 'value': bigIntToHex(value),
    };
    final overrides = stateOverride == null
        ? null
        : serializeStateOverride(stateOverride);
    try {
      final result = await rpc.request('eth_estimateGas', [
        txObject,
        resolveBlockParam(blockNumber: blockNumber, blockTag: blockTag),
        ?overrides,
      ]);
      return hexToBigInt(result as String);
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        wrapEstimateGasError(
          error,
          chain: chain,
          from: from,
          to: to,
          data: data,
          value: value,
        ),
        stackTrace,
      );
    }
  }

  /// Estimates EIP-1559 `maxFeePerGas`/`maxPriorityFeePerGas` for a
  /// transaction likely to be included soon: `maxPriorityFeePerGas` comes
  /// from `eth_maxPriorityFeePerGas` (falling back to 1.5 gwei if the node
  /// doesn't support it), and `maxFeePerGas` is `baseFeePerGas *
  /// baseFeeMultiplier + maxPriorityFeePerGas` — the same heuristic viem's
  /// default estimator uses, with the same default [baseFeeMultiplier] of
  /// 1.2 (or the chain's [Chain.baseFeeMultiplier]). A caller-supplied
  /// [maxPriorityFeePerGas] is used as the tip, in the sum as well, as viem
  /// does with `request.maxPriorityFeePerGas`. Throws an [ArgumentError] if
  /// the multiplier is below 1, like viem's `BaseFeeScalarError`.
  Future<({BigInt maxFeePerGas, BigInt maxPriorityFeePerGas})>
  estimateFeesPerGas({
    double? baseFeeMultiplier,
    BigInt? maxPriorityFeePerGas,
  }) async {
    baseFeeMultiplier ??= chain?.baseFeeMultiplier ?? 1.2;
    if (baseFeeMultiplier < 1) {
      throw ArgumentError.value(
        baseFeeMultiplier,
        'baseFeeMultiplier',
        'must be at least 1',
      );
    }
    final block = await getBlock();
    final baseFeePerGas = block?.baseFeePerGas;
    if (baseFeePerGas == null) {
      throw StateError(
        'estimateFeesPerGas requires an EIP-1559 chain (the latest block has no baseFeePerGas).',
      );
    }

    var tip = maxPriorityFeePerGas;
    if (tip == null) {
      try {
        final result = await rpc.request('eth_maxPriorityFeePerGas');
        tip = hexToBigInt(result as String);
      } catch (_) {
        tip = _fallbackMaxPriorityFeePerGas;
      }
    }

    // Scale in integers, as viem does, so 1.2 does not pick up float noise.
    final decimals = baseFeeMultiplier.toString().split('.').last.length;
    final denominator = BigInt.from(10).pow(decimals);
    final scaled = BigInt.from(
      (baseFeeMultiplier * denominator.toInt()).round(),
    );
    final maxFeePerGas = baseFeePerGas * scaled ~/ denominator + tip;
    return (maxFeePerGas: maxFeePerGas, maxPriorityFeePerGas: tip);
  }

  /// Historical base fees, gas-used ratios, and (if [rewardPercentiles] is
  /// given) priority-fee percentiles for the [blockCount] blocks ending at
  /// [newestBlockNumber]/[newestBlockTag] (`eth_feeHistory`).
  Future<FeeHistory> getFeeHistory({
    required int blockCount,
    BigInt? newestBlockNumber,
    String newestBlockTag = 'latest',
    List<double>? rewardPercentiles,
  }) async {
    final result = await rpc.request('eth_feeHistory', [
      intToHex(blockCount),
      resolveBlockParam(
        blockNumber: newestBlockNumber,
        blockTag: newestBlockTag,
      ),
      rewardPercentiles ?? const <double>[],
    ]);
    return FeeHistory.fromJson(result as Map<String, dynamic>);
  }
}
