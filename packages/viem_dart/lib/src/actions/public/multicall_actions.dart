import 'dart:typed_data';

import '../../abi/abi_item.dart';
import '../../abi/function_data.dart';
import '../../client/client.dart';
import '../../errors/abi_error.dart';
import '../../errors/base_error.dart';
import '../../errors/contract_error.dart';
import '../../errors/wrap_error.dart';
import 'multicall_raw.dart';

/// A single call to batch into a [MulticallActions.multicall] request: the
/// function [abi] of the contract at [address], called with [args].
class MulticallCall {
  /// Creates a call. [errors] are the `error` items of the contract's ABI, to
  /// decode a custom revert against (without them only `Error` and `Panic`
  /// are decoded, and other revert data gives the selector as `signature`).
  const MulticallCall({
    required this.address,
    required this.abi,
    this.args = const [],
    this.errors = const [],
  });

  /// The contract to call.
  final String address;

  /// The function to call.
  final AbiFunction abi;

  /// The arguments of the call.
  final List<Object?> args;

  /// The custom errors to decode a revert against.
  final List<AbiError> errors;
}

/// The outcome of one [MulticallCall]: when [success], `result` is the
/// function's decoded return value(s) (a single value if it has exactly one
/// output, otherwise the ordered list) and `error` is `null`; otherwise
/// `result` is `null` and `error` is the failure, as viem's `{ status:
/// 'failure', error }` has it. For a call that failed, `error` is a
/// `ContractFunctionExecutionError` (see [MulticallActions.multicall]).
typedef MulticallResult = ({bool success, Object? result, Object? error});

/// Batches multiple contract calls into a single `eth_call` via
/// [Multicall3](https://www.multicall3.com), deployed at the same address
/// on 250+ chains.
extension MulticallActions on PublicClient {
  /// The canonical Multicall3 deployment address (identical across every
  /// chain it's deployed on).
  static const String multicall3Address =
      '0xcA11bde05977b3631167028862bE2a173976CA11';

  /// Executes [calls] in one `eth_call` against [multicallAddress]
  /// (defaults to [multicall3Address]), returning one [MulticallResult] per
  /// call, in the same order.
  ///
  /// As in viem, every call is sent to Multicall3 with `allowFailure: true`
  /// and [allowFailure] (default `true`) is applied here. A call that fails
  /// is a `ContractFunctionExecutionError` (function, address, arguments)
  /// whose cause is
  ///
  /// - a `ContractFunctionRevertedError` when the call reverted, with the
  ///   revert data decoded (`Error`, `Panic` and the call's `errors`);
  /// - a `ContractFunctionZeroDataError` when the call returned no data but
  ///   the function has outputs (also for a call that could not be encoded:
  ///   viem sends empty call data for it and reports the zero data, not the
  ///   encoding error);
  /// - the decoding error when the data does not decode.
  ///
  /// When the whole request fails (the node errors, or answers `0x`), the
  /// error is a `ContractFunctionExecutionError` for `aggregate3` on
  /// [multicallAddress] and every call gets it as its `error`.
  ///
  /// With `allowFailure: false` the first such error is thrown instead (an
  /// encoding failure before any request), and every returned result is a
  /// success. Multicall3 answering with another number of results than
  /// [calls] throws a `ViemError` 'multicall results mismatch', whatever
  /// `allowFailure` is.
  ///
  /// Differences from viem: results are always [MulticallResult] records (viem
  /// returns bare values for `allowFailure: false`); `allowFailure` is not
  /// per call; there is no `batchSize` (one `aggregate3` call carries all
  /// [calls], so a whole-request failure fails all of them), `deployless`,
  /// `account` or `stateOverride`; the chain's Multicall3 address is not
  /// looked up.
  Future<List<MulticallResult>> multicall({
    required List<MulticallCall> calls,
    bool allowFailure = true,
    String multicallAddress = multicall3Address,
    BigInt? blockNumber,
    String blockTag = 'latest',
  }) async {
    ContractFunctionExecutionError wrap(Object error, MulticallCall call) =>
        wrapContractError(
          error,
          abi: call.abi,
          errors: call.errors,
          args: call.args,
          address: call.address,
        );

    // viem encodes every call first; one that cannot be encoded is thrown
    // (without `allowFailure`) or sent with empty call data.
    final encoded = <List<Object?>>[];
    final notEncoded = <int>{};
    for (var i = 0; i < calls.length; i++) {
      final call = calls[i];
      try {
        encoded.add(
          aggregate3Entry(
            call.address,
            encodeFunctionData(call.abi, call.args),
          ),
        );
      } on Object catch (error) {
        if (!allowFailure) throw wrap(error, call);
        notEncoded.add(i);
        encoded.add(aggregate3Entry(call.address, Uint8List(0)));
      }
    }

    List<({bool success, Uint8List returnData})> raw;
    try {
      raw = await aggregate3Raw(
        this,
        encodedCalls: encoded,
        multicallAddress: multicallAddress,
        blockNumber: blockNumber,
        blockTag: blockTag,
      );
    } on Object catch (error) {
      final failure = wrapContractError(
        error,
        abi: aggregate3Abi,
        errors: const [],
        args: [encoded],
        address: multicallAddress,
      );
      if (!allowFailure) throw failure;
      return [
        for (final _ in calls) (success: false, result: null, error: failure),
      ];
    }

    // viem checks the count before it reads any result, and throws it as is.
    if (raw.length != calls.length) {
      throw const ViemError('multicall results mismatch');
    }

    return [
      for (var i = 0; i < calls.length; i++)
        _outcome(calls[i], raw[i], notEncoded.contains(i), allowFailure, wrap),
    ];
  }
}

MulticallResult _outcome(
  MulticallCall call,
  ({bool success, Uint8List returnData}) raw,
  bool notEncoded,
  bool allowFailure,
  ContractFunctionExecutionError Function(Object, MulticallCall) wrap,
) {
  ContractFunctionExecutionError failure;
  if (notEncoded) {
    failure = wrap(const AbiDecodingZeroDataError(), call);
  } else if (!raw.success) {
    failure = wrapRevertData(
      raw.returnData,
      abi: call.abi,
      errors: call.errors,
      args: call.args,
      address: call.address,
    );
  } else {
    try {
      final outputs = decodeReturnData(call.abi, raw.returnData);
      return (
        success: true,
        result: outputs.length == 1 ? outputs.single : outputs,
        error: null,
      );
    } on Object catch (error) {
      failure = wrap(error, call);
    }
  }
  if (!allowFailure) throw failure;
  return (success: false, result: null, error: failure);
}
