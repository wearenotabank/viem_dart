import 'dart:typed_data';

import '../chain/chain.dart';
import '../client/transaction_receipt.dart';
import '../utils/hex.dart';
import '../utils/units.dart';
import 'base_error.dart';
import 'pretty_print.dart';

/// Thrown when a transaction request specifies both a legacy `gasPrice`
/// and an EIP-1559 `maxFeePerGas`/`maxPriorityFeePerGas` — only one fee
/// model applies at a time.
class FeeConflictError extends ViemError {
  /// Creates a [FeeConflictError].
  const FeeConflictError()
    : super(
        'Cannot specify both a `gasPrice` and a `maxFeePerGas`/`maxPriorityFeePerGas`.',
        metaMessages: const [
          'Use `maxFeePerGas`/`maxPriorityFeePerGas` for EIP-1559 compatible '
              'networks, and `gasPrice` for others.',
        ],
      );
}

/// Thrown before signing when a request's tip (`maxPriorityFeePerGas`) is
/// above its fee cap (`maxFeePerGas`), as viem's `TipAboveFeeCapError` — a
/// node would reject such a transaction.
class TipAboveFeeCapError extends ViemError {
  /// Creates a [TipAboveFeeCapError] for [maxPriorityFeePerGas] and
  /// [maxFeePerGas].
  TipAboveFeeCapError({
    required this.maxPriorityFeePerGas,
    required this.maxFeePerGas,
  }) : super(
         'The provided tip (`maxPriorityFeePerGas` = '
         '${formatGwei(maxPriorityFeePerGas)} gwei) cannot be higher than the '
         'fee cap (`maxFeePerGas` = ${formatGwei(maxFeePerGas)} gwei).',
       );

  /// The request's tip.
  final BigInt maxPriorityFeePerGas;

  /// The request's fee cap.
  final BigInt maxFeePerGas;
}

/// Thrown before signing when a transaction's chain id is 0 or below, as
/// viem's `InvalidChainIdError`.
class InvalidChainIdError extends ViemError {
  /// Creates an [InvalidChainIdError] for [chainId].
  InvalidChainIdError({required this.chainId})
    : super('Chain ID "$chainId" is invalid.');

  /// The rejected chain id.
  final BigInt chainId;
}

/// Thrown before signing when a transaction's fee cap (`maxFeePerGas`, or the
/// `gasPrice` of a legacy or EIP-2930 transaction) is above 2^256 - 1, as
/// viem's `FeeCapTooHighError`.
class FeeCapTooHighError extends ViemError {
  /// Creates a [FeeCapTooHighError] for [maxFeePerGas].
  FeeCapTooHighError({required this.maxFeePerGas})
    : super(
        'The fee cap (`maxFeePerGas` = ${formatGwei(maxFeePerGas)} gwei) '
        'cannot be higher than the maximum allowed value (2^256-1).',
      );

  /// The rejected fee cap.
  final BigInt maxFeePerGas;
}

/// Thrown before signing when an EIP-4844 transaction has no blob versioned
/// hash, as viem's `EmptyBlobError`.
class EmptyBlobError extends ViemError {
  /// Creates an [EmptyBlobError].
  const EmptyBlobError() : super('Blob data must not be empty.');
}

/// Thrown before signing when a blob versioned hash is not 32 bytes long, as
/// viem's `InvalidVersionedHashSizeError`.
class InvalidVersionedHashSizeError extends ViemError {
  /// Creates an [InvalidVersionedHashSizeError] for [hash] of [size] bytes.
  InvalidVersionedHashSizeError({required this.hash, required this.size})
    : super(
        'Versioned hash "${bytesToHex(hash)}" size is invalid.',
        metaMessages: ['Expected: 32', 'Received: $size'],
      );

  /// The rejected hash.
  final Uint8List hash;

  /// Its length in bytes.
  final int size;
}

/// Thrown before signing when a blob versioned hash does not start with the
/// KZG version byte `0x01`, as viem's `InvalidVersionedHashVersionError`.
class InvalidVersionedHashVersionError extends ViemError {
  /// Creates an [InvalidVersionedHashVersionError] for [hash] with [version].
  InvalidVersionedHashVersionError({required this.hash, required this.version})
    : super(
        'Versioned hash "${bytesToHex(hash)}" version is invalid.',
        metaMessages: ['Expected: 1', 'Received: $version'],
      );

  /// The rejected hash.
  final Uint8List hash;

  /// Its first byte.
  final int version;
}

/// Thrown when a transaction lookup (by hash, or by block + index) finds
/// nothing.
class TransactionNotFoundError extends ViemError {
  /// Creates a [TransactionNotFoundError], optionally for a specific
  /// [hash].
  TransactionNotFoundError({this.hash})
    : super(
        hash != null
            ? 'Transaction with hash "$hash" could not be found.'
            : 'Transaction could not be found.',
      );

  final String? hash;
}

/// Thrown when a transaction's mined receipt has `status: reverted`.
class TransactionReceiptRevertedError extends ViemError {
  /// Creates a [TransactionReceiptRevertedError] for the reverted
  /// [receipt].
  TransactionReceiptRevertedError({required this.receipt})
    : super(
        'Transaction with hash "${receipt.transactionHash}" reverted.',
        metaMessages: [
          'The receipt marked the transaction as "reverted". This could '
              'mean that the function on the contract you are trying to '
              'call threw an error.',
          '',
          'You can attempt to extract the revert reason by re-running the '
              'call with `call` (or `readContract`/`simulateContract` for a '
              'known ABI) against the same block.',
        ],
      );

  final TransactionReceipt receipt;
}

/// Thrown when polling for a transaction's confirmation
/// (`waitForTransactionReceipt`) exceeds its timeout.
class WaitForTransactionReceiptTimeoutError extends ViemError {
  /// Creates a [WaitForTransactionReceiptTimeoutError] for the pending
  /// transaction [hash].
  WaitForTransactionReceiptTimeoutError({required this.hash})
    : super(
        'Timed out while waiting for transaction with hash "$hash" to be confirmed.',
      );

  final String hash;
}

/// Thrown by `waitForCallsStatus` when an EIP-5792 batch-call id stays
/// pending (status `100`) past its timeout.
class WaitForCallsStatusTimeoutError extends ViemError {
  /// Creates a [WaitForCallsStatusTimeoutError] for the pending batch [id].
  WaitForCallsStatusTimeoutError({required this.id})
    : super(
        'Timed out while waiting for calls batch with id "$id" to complete.',
      );

  final String id;
}

/// Thrown when `sendTransaction` fails (viem's `TransactionExecutionError`,
/// from `getTransactionError`): wraps the failure as [cause] and shows the
/// request as `Request Arguments:`. [cause] is an `ExecutionRevertedError`
/// when the node reports a revert (a failed gas estimate included), and the
/// original error otherwise. `writeContract` and `deployContract` fail with
/// this error too, `writeContract` inside a `ContractFunctionExecutionError`.
///
/// viem also shows `gasPrice`, which the request of this port does not
/// have; the other fields are shown as viem shows them, with one difference:
/// viem shows the `chain:` line only for a chain passed to the call and
/// otherwise names the currency of `value` `ETH`. This port has no per-call
/// chain, so the wallet client's chain is always shown and names the
/// currency (a client without a chain gives no `chain:` line and `ETH`).
class TransactionExecutionError extends ViemError {
  /// Creates a [TransactionExecutionError] around [cause] for a request with
  /// the given arguments. [chain], when given, is shown and names the
  /// currency of [value].
  TransactionExecutionError({
    required Object cause,
    this.chain,
    this.from,
    this.to,
    this.value,
    this.data,
    this.gas,
    this.maxFeePerGas,
    this.maxPriorityFeePerGas,
    this.nonce,
  }) : super(
         cause is ViemError ? cause.shortMessage : '$cause',
         metaMessages: _metaMessages(
           cause,
           'Request Arguments:',
           chain: chain,
           from: from,
           to: to,
           value: value,
           data: data,
           gas: gas,
           maxFeePerGas: maxFeePerGas,
           maxPriorityFeePerGas: maxPriorityFeePerGas,
           nonce: nonce,
         ),
         cause: cause,
       );

  /// The chain of the client, if it has one.
  final Chain? chain;

  /// The sender, if known.
  final String? from;

  /// The address the transaction goes to (`null` for a deployment).
  final String? to;

  /// The value sent, if given.
  final BigInt? value;

  /// The call data, if given.
  final String? data;

  /// The gas limit, if given.
  final BigInt? gas;

  /// The fee cap, if given.
  final BigInt? maxFeePerGas;

  /// The tip, if given.
  final BigInt? maxPriorityFeePerGas;

  /// The nonce, if given.
  final int? nonce;
}

/// Thrown when `estimateGas` fails (viem's `EstimateGasExecutionError`, from
/// `getEstimateGasError`): wraps the failure as [cause] and shows the request
/// as `Estimate Gas Arguments:`. [cause] is an `ExecutionRevertedError` when
/// the node reports a revert, and the original error otherwise.
///
/// viem also shows the gas price, the fee fields and the nonce, which
/// `estimateGas` of this port does not take; the other fields are shown as
/// viem shows them (the chain line is shown by [TransactionExecutionError]
/// only, as in viem).
class EstimateGasExecutionError extends ViemError {
  /// Creates an [EstimateGasExecutionError] around [cause] for an estimate
  /// with the given arguments. [chain], when given, names the currency of
  /// [value].
  EstimateGasExecutionError({
    required Object cause,
    Chain? chain,
    this.from,
    this.to,
    this.value,
    this.data,
  }) : super(
         cause is ViemError ? cause.shortMessage : '$cause',
         metaMessages: _metaMessages(
           cause,
           'Estimate Gas Arguments:',
           from: from,
           to: to,
           value: value,
           data: data,
           symbol: chain?.nativeCurrency.symbol,
         ),
         cause: cause,
       );

  /// The sender, if given.
  final String? from;

  /// The address the estimate is for (`null` for a deployment).
  final String? to;

  /// The value sent, if given.
  final BigInt? value;

  /// The call data, if given.
  final String? data;
}

List<String> _metaMessages(
  Object cause,
  String title, {
  Chain? chain,
  String? from,
  String? to,
  BigInt? value,
  String? data,
  BigInt? gas,
  BigInt? maxFeePerGas,
  BigInt? maxPriorityFeePerGas,
  int? nonce,
  String? symbol,
}) {
  final arguments = prettyPrint({
    'chain': chain == null ? null : '${chain.name} (id: ${chain.id})',
    'from': from,
    'to': to,
    'value': value == null
        ? null
        : '${formatEther(value)} ${chain?.nativeCurrency.symbol ?? symbol ?? 'ETH'}',
    'data': data,
    'gas': gas,
    'maxFeePerGas': maxFeePerGas == null
        ? null
        : '${formatGwei(maxFeePerGas)} gwei',
    'maxPriorityFeePerGas': maxPriorityFeePerGas == null
        ? null
        : '${formatGwei(maxPriorityFeePerGas)} gwei',
    'nonce': nonce,
  });
  return [
    if (cause is ViemError && cause.metaMessages.isNotEmpty) ...[
      ...cause.metaMessages,
      ' ',
    ],
    title,
    if (arguments.isNotEmpty) arguments,
  ];
}
