import 'dart:typed_data';

import '../../client/transaction_request.dart';
import '../../client/wallet_client.dart';
import '../../errors/address_error.dart';
import '../../errors/node_error.dart';
import '../../errors/transaction_error.dart';
import '../../errors/wrap_error.dart';
import '../../transactions/eip1559_transaction.dart';
import '../../transactions/eip2930_transaction.dart';
import '../../transactions/eip4844_transaction.dart';
import '../../transactions/eip7702_transaction.dart';
import '../../transactions/assert_transaction.dart';
import '../../transactions/legacy_transaction.dart';
import '../../transactions/transaction_envelope.dart';
import '../../utils/hex.dart';
import '../assert_request.dart';
import '../public/gas_actions.dart'; // for PublicClient.estimateGas()/estimateFeesPerGas()
import '../public/public_actions.dart'; // for PublicClient.getChainId()/getTransactionCount()

/// Transaction-sending actions available on every [WalletClient].
extension WalletActions on WalletClient {
  /// Signs [tx] with the client's own [WalletClient.account], dispatching to
  /// the type-specific serializer/signer pair for whichever
  /// [TransactionEnvelope] variant [tx] is, and returns the raw signed
  /// transaction as hex — ready for [sendRawTransaction].
  ///
  /// Runs viem's local checks first (see [assertTransactionEnvelope], the
  /// `assertTransaction*` of viem's serialiser) and signs nothing when one
  /// fails: an invalid `to` throws [InvalidAddressError], a chain id of 0 or
  /// below [InvalidChainIdError], a fee cap above 2^256 - 1
  /// [FeeCapTooHighError], a tip above the fee cap [TipAboveFeeCapError]; an
  /// EIP-4844 envelope without blob hashes, or with one that is not 32 bytes
  /// or not of version 1, throws [EmptyBlobError],
  /// [InvalidVersionedHashSizeError] or [InvalidVersionedHashVersionError];
  /// an EIP-7702 authorisation with an invalid address throws
  /// [InvalidAddressError]. An empty `to` is no `to`, as in viem's
  /// serialiser. The check that the node's chain matches the envelope's
  /// (viem's `assertCurrentChain`) is not ported.
  String signTransaction(TransactionEnvelope tx) {
    assertTransactionEnvelope(tx);
    final signed = switch (tx) {
      LegacyTransaction() => signLegacyTransaction(tx, account),
      Eip2930Transaction() => signEip2930Transaction(tx, account),
      Eip1559Transaction() => signEip1559Transaction(tx, account),
      Eip7702Transaction() => signEip7702Transaction(tx, account),
      Eip4844Transaction() => signEip4844Transaction(tx, account),
    };
    final serialized = switch (signed) {
      LegacyTransaction s => serializeLegacyTransaction(s),
      Eip2930Transaction s => serializeEip2930Transaction(s),
      Eip1559Transaction s => serializeEip1559Transaction(s),
      Eip7702Transaction s => serializeEip7702Transaction(s),
      Eip4844Transaction s => serializeEip4844Transaction(s),
    };
    return bytesToHex(serialized);
  }

  /// Fills in [from] (defaulting to the client's own [WalletClient.account]),
  /// [nonce], [gas], and EIP-1559 fee fields for a transaction, ready to be
  /// signed and sent. Doesn't sign or submit anything itself.
  Future<TransactionRequest> prepareTransactionRequest({
    String? from,
    String? to,
    BigInt? value,
    String? data,
    int? nonce,
    BigInt? gas,
    BigInt? maxFeePerGas,
    BigInt? maxPriorityFeePerGas,
  }) async {
    final sender = from ?? account.address;
    assertRequestAddresses(from: sender, to: to);

    final resolvedNonce =
        nonce ?? await getTransactionCount(sender, blockTag: 'pending');

    var resolvedMaxFeePerGas = maxFeePerGas;
    var resolvedMaxPriorityFeePerGas = maxPriorityFeePerGas;
    if (resolvedMaxFeePerGas == null || resolvedMaxPriorityFeePerGas == null) {
      // The caller's tip, when given, goes into the filled fee cap too.
      final fees = await estimateFeesPerGas(
        maxPriorityFeePerGas: resolvedMaxPriorityFeePerGas,
      );
      resolvedMaxFeePerGas ??= fees.maxFeePerGas;
      resolvedMaxPriorityFeePerGas ??= fees.maxPriorityFeePerGas;
    }

    // Reject locally what a node would reject, before anything is signed.
    assertTipBelowFeeCap(
      maxPriorityFeePerGas: resolvedMaxPriorityFeePerGas,
      maxFeePerGas: resolvedMaxFeePerGas,
    );

    final resolvedGas =
        gas ??
        await estimateGas(from: sender, to: to, data: data, value: value);
    final chainId = await getChainId();

    return TransactionRequest(
      from: sender,
      to: to,
      value: value,
      data: data,
      nonce: resolvedNonce,
      gas: resolvedGas,
      maxFeePerGas: resolvedMaxFeePerGas,
      maxPriorityFeePerGas: resolvedMaxPriorityFeePerGas,
      chainId: chainId,
    );
  }

  /// Fills in nonce/gas/EIP-1559 fees via [prepareTransactionRequest],
  /// signs the resulting transaction with the client's own
  /// [WalletClient.account] via [signTransaction], and submits it via
  /// [sendRawTransaction] — returning its hash.
  ///
  /// A failure after the addresses are checked is thrown as a
  /// [TransactionExecutionError] (viem's `getTransactionError`), whose
  /// `cause` is an [ExecutionRevertedError] when the node reports a revert
  /// (a failed gas estimate included, whose [EstimateGasExecutionError] is
  /// below it) and the original error otherwise; the request is shown as
  /// `Request Arguments:`. An invalid address ([InvalidAddressError]) is
  /// thrown first, unwrapped (viem wraps it), as for `call`. An empty [to] is
  /// no `to` (a contract creation): left out of the gas estimate and signed
  /// as no `to`, as viem treats it. viem's other
  /// node errors (nonce too low, insufficient funds and so on) are not ported:
  /// such a failure is the cause as the node sent it.
  Future<String> sendTransaction({
    String? from,
    String? to,
    BigInt? value,
    String? data,
    int? nonce,
    BigInt? gas,
    BigInt? maxFeePerGas,
    BigInt? maxPriorityFeePerGas,
  }) async {
    final sender = from ?? account.address;
    assertRequestAddresses(from: sender, to: to);
    try {
      final request = await prepareTransactionRequest(
        from: from,
        to: to,
        value: value,
        data: data,
        nonce: nonce,
        gas: gas,
        maxFeePerGas: maxFeePerGas,
        maxPriorityFeePerGas: maxPriorityFeePerGas,
      );
      final tx = Eip1559Transaction(
        chainId: request.chainId,
        nonce: BigInt.from(request.nonce),
        maxPriorityFeePerGas: request.maxPriorityFeePerGas!,
        maxFeePerGas: request.maxFeePerGas!,
        gasLimit: request.gas,
        to: request.to,
        value: request.value ?? BigInt.zero,
        data: request.data == null ? Uint8List(0) : hexToBytes(request.data!),
        accessList: const [],
      );
      return await sendRawTransaction(signTransaction(tx));
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        wrapTransactionError(
          error,
          chain: chain,
          from: sender,
          to: to,
          data: data,
          value: value,
          gas: gas,
          maxFeePerGas: maxFeePerGas,
          maxPriorityFeePerGas: maxPriorityFeePerGas,
          nonce: nonce,
        ),
        stackTrace,
      );
    }
  }

  /// Submits an already-signed raw transaction (`eth_sendRawTransaction`),
  /// returning its hash.
  Future<String> sendRawTransaction(String signedTransaction) async {
    final result = await rpc.request('eth_sendRawTransaction', [
      signedTransaction,
    ]);
    return result as String;
  }
}
