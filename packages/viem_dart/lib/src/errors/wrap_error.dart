import 'dart:typed_data';

import '../abi/abi_item.dart';
import '../chain/chain.dart';
import '../utils/hex.dart';
import 'abi_error.dart';
import 'base_error.dart';
import 'contract_error.dart';
import 'node_error.dart';
import 'rpc_error.dart';
import 'transaction_error.dart';

/// Wraps [error], raised by an `eth_call`, as viem's `getCallError` does: in
/// a [CallExecutionError] whose cause is an [ExecutionRevertedError] when
/// the node reports a revert (code `3`, or a message matching
/// [ExecutionRevertedError.nodeMessage]), and [error] itself otherwise.
CallExecutionError wrapCallError(
  Object error, {
  Chain? chain,
  String? from,
  String? to,
  String? data,
  BigInt? value,
  BigInt? gas,
}) => CallExecutionError(
  cause: nodeErrorOf(error),
  chain: chain,
  from: from,
  to: to,
  data: data,
  value: value,
  gas: gas,
);

/// Wraps [error], raised by `sendTransaction`, as viem's `getTransactionError`
/// does: in a [TransactionExecutionError] whose cause is an
/// [ExecutionRevertedError] when the node reports a revert (see
/// [nodeErrorOf]), and [error] itself otherwise.
TransactionExecutionError wrapTransactionError(
  Object error, {
  Chain? chain,
  String? from,
  String? to,
  String? data,
  BigInt? value,
  BigInt? gas,
  BigInt? maxFeePerGas,
  BigInt? maxPriorityFeePerGas,
  int? nonce,
}) => TransactionExecutionError(
  cause: nodeErrorOf(error),
  chain: chain,
  from: from,
  to: to,
  data: data,
  value: value,
  gas: gas,
  maxFeePerGas: maxFeePerGas,
  maxPriorityFeePerGas: maxPriorityFeePerGas,
  nonce: nonce,
);

/// Wraps [error], raised by `estimateGas`, as viem's `getEstimateGasError`
/// does: in an [EstimateGasExecutionError] whose cause is an
/// [ExecutionRevertedError] when the node reports a revert (see
/// [nodeErrorOf]), and [error] itself otherwise.
EstimateGasExecutionError wrapEstimateGasError(
  Object error, {
  Chain? chain,
  String? from,
  String? to,
  String? data,
  BigInt? value,
}) => EstimateGasExecutionError(
  cause: nodeErrorOf(error),
  chain: chain,
  from: from,
  to: to,
  data: data,
  value: value,
);

/// viem's `getNodeError`, for the one node error this port has: an
/// [ExecutionRevertedError] around [error] when the node reports a revert
/// (an [RpcError] of code `3` in the cause chain, or an [RpcError] in it
/// whose message matches [ExecutionRevertedError.nodeMessage]), and [error]
/// itself otherwise (viem's other node errors, nonce, fee cap and so on, are
/// not ported; viem's `UnknownNodeError` is replaced by the error itself, as
/// viem's own wrappers do).
///
/// The chain is searched, so a revert below an [EstimateGasExecutionError]
/// is found again by the wrapper above it, as in viem.
Object nodeErrorOf(Object error) {
  if (error is! ViemError) return error;
  final coded = error.walk((e) => e is RpcError && e.code == 3);
  if (coded is RpcError) {
    return ExecutionRevertedError(cause: error, message: coded.details);
  }
  final rpc = error.walk((e) => e is RpcError);
  if (rpc is RpcError &&
      ExecutionRevertedError.nodeMessage.hasMatch(rpc.details.toLowerCase())) {
    return ExecutionRevertedError(cause: error, message: rpc.details);
  }
  return error;
}

/// Wraps [error], raised while calling [functionName], as viem's
/// `getContractError` does: in a [ContractFunctionExecutionError] whose cause
/// is
///
/// - a [ContractFunctionZeroDataError] for an [AbiDecodingZeroDataError]
///   (the call returned no data but the function has outputs);
/// - a [ContractFunctionRevertedError] when the node reports a revert, under
///   the condition of [RpcError.isExecutionReverted], decoded against
///   [errors] and Solidity's `Error` / `Panic`;
/// - [error] itself otherwise.
///
/// The revert is looked for in the cause chain, so a [CallExecutionError]
/// from `call` is looked through.
ContractFunctionExecutionError wrapContractError(
  Object error, {
  required AbiFunction abi,
  required List<AbiError> errors,
  required List<Object?> args,
  String? address,
  String? sender,
}) {
  final functionName = abi.name;
  final Object cause = _causeOf(error, functionName, errors);
  return ContractFunctionExecutionError(
    functionName: functionName,
    cause: cause,
    contractAddress: address,
    args: args,
    abi: abi,
    sender: sender,
  );
}

/// The revert of a multicall sub-call that failed with [returnData] (a
/// `success: false` result), wrapped as a direct call's revert is.
ContractFunctionExecutionError wrapRevertData(
  Uint8List returnData, {
  required AbiFunction abi,
  required List<AbiError> errors,
  required List<Object?> args,
  String? address,
}) => ContractFunctionExecutionError(
  functionName: abi.name,
  cause: ContractFunctionRevertedError(
    functionName: abi.name,
    errors: errors,
    raw: returnData,
  ),
  contractAddress: address,
  args: args,
  abi: abi,
);

Object _causeOf(Object error, String functionName, List<AbiError> errors) {
  if (error is AbiDecodingZeroDataError) {
    return ContractFunctionZeroDataError(
      functionName: functionName,
      cause: error,
    );
  }
  final rpc = error is RpcError
      ? error
      : error is ViemError
      ? error.walk((e) => e is RpcError)
      : null;
  if (rpc is RpcError && rpc.isExecutionReverted) {
    return ContractFunctionRevertedError(
      functionName: functionName,
      errors: errors,
      raw: _bytesOf(rpc.revertData),
      message: rpc.details,
      cause: error,
    );
  }
  return error;
}

Uint8List? _bytesOf(Object? data) {
  if (data is! String || !isHex(data)) return null;
  try {
    return hexToBytes(data);
  } on Object {
    return null;
  }
}
