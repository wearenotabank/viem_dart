import 'dart:typed_data';

import '../../abi/abi_item.dart';
import '../../abi/function_data.dart';
import '../../abi/human_readable/parse_abi.dart';
import '../../client/client.dart';
import '../../errors/abi_error.dart';
import '../../utils/hex.dart';
import 'multicall_actions.dart';
import 'state_actions.dart'; // for PublicClient.call()

/// Multicall3's `aggregate3`, the function behind
/// [MulticallActions.multicall]. Not exported.
final AbiFunction aggregate3Abi =
    parseAbiItem(
          'function aggregate3((address target, bool allowFailure, bytes callData)[] calls) '
          'returns ((bool success, bytes returnData)[] returnData)',
        )
        as AbiFunction;

/// One entry of `aggregate3`'s `calls` argument, as ABI-encoding takes it:
/// `[target, allowFailure, callData]`. `allowFailure` is always `true`, as
/// viem sends it, so Multicall3 never reverts for a failed sub-call and the
/// caller applies its own `allowFailure` to the result.
List<Object?> aggregate3Entry(String target, Uint8List callData) => [
  target,
  true,
  callData,
];

/// The `aggregate3` call behind [MulticallActions.multicall], returning each
/// call's `success` and `returnData` undecoded, so that a caller can decode
/// (and fail) per call. [encodedCalls] are [aggregate3Entry] values. Throws
/// what `call` throws, and [AbiDecodingZeroDataError] when the node answers
/// `0x`. Not exported.
Future<List<({bool success, Uint8List returnData})>> aggregate3Raw(
  PublicClient client, {
  required List<List<Object?>> encodedCalls,
  required String multicallAddress,
  required BigInt? blockNumber,
  required String blockTag,
}) async {
  final data = encodeFunctionData(aggregate3Abi, [encodedCalls]);
  final rawResult = await client.call(
    to: multicallAddress,
    data: bytesToHex(data),
    blockNumber: blockNumber,
    blockTag: blockTag,
  );
  final decoded =
      decodeReturnData(aggregate3Abi, hexToBytes(rawResult)).single
          as List<Object?>;
  return [
    for (final entry in decoded.cast<List<Object?>>())
      (success: entry[0]! as bool, returnData: entry[1]! as Uint8List),
  ];
}

/// [aggregate3Raw] for [calls], each encoded with `allowFailure: true`. A
/// call that cannot be encoded fails the whole request. Not exported.
Future<List<({bool success, Uint8List returnData})>> multicallRaw(
  PublicClient client, {
  required List<MulticallCall> calls,
  required String multicallAddress,
  required BigInt? blockNumber,
  required String blockTag,
}) => aggregate3Raw(
  client,
  encodedCalls: [
    for (final c in calls)
      aggregate3Entry(c.address, encodeFunctionData(c.abi, c.args)),
  ],
  multicallAddress: multicallAddress,
  blockNumber: blockNumber,
  blockTag: blockTag,
);

/// Decodes [returnData] against the outputs of [abi], as viem's
/// `decodeFunctionResult` does: empty data for a function with outputs is an
/// [AbiDecodingZeroDataError] (the caller turns it into a
/// `ContractFunctionZeroDataError`).
List<Object?> decodeReturnData(AbiFunction abi, Uint8List returnData) {
  if (abi.outputs.isNotEmpty && returnData.isEmpty) {
    throw const AbiDecodingZeroDataError();
  }
  return decodeFunctionResult(abi, returnData);
}
