import '../errors/address_error.dart';
import '../errors/transaction_error.dart';
import '../utils/address.dart';
import 'transaction_envelope.dart';

/// The largest value of a 256-bit unsigned integer, the cap on a fee.
final BigInt _maxUint256 = (BigInt.one << 256) - BigInt.one;

/// The version byte of an EIP-4844 versioned hash (KZG).
const int _versionedHashVersionKzg = 1;

/// Rejects a tip ([maxPriorityFeePerGas]) above the fee cap ([maxFeePerGas])
/// with [TipAboveFeeCapError], as viem's `assertRequest` and
/// `assertTransactionEIP1559` do.
void assertTipBelowFeeCap({
  required BigInt maxPriorityFeePerGas,
  required BigInt maxFeePerGas,
}) {
  if (maxPriorityFeePerGas > maxFeePerGas) {
    throw TipAboveFeeCapError(
      maxPriorityFeePerGas: maxPriorityFeePerGas,
      maxFeePerGas: maxFeePerGas,
    );
  }
}

void _assertTo(String? to) {
  if (to != null && to.isNotEmpty && !isAddress(to)) {
    throw InvalidAddressError(address: to);
  }
}

void _assertChainId(BigInt chainId) {
  if (chainId <= BigInt.zero) throw InvalidChainIdError(chainId: chainId);
}

void _assertFeeCap(BigInt fee) {
  if (fee > _maxUint256) throw FeeCapTooHighError(maxFeePerGas: fee);
}

/// viem's `assertTransactionLegacy`: an invalid `to` throws
/// [InvalidAddressError], a chain id (when set) of 0 or below
/// [InvalidChainIdError], a `gasPrice` above 2^256 - 1 [FeeCapTooHighError].
/// (viem's check that no `maxFeePerGas` / `maxPriorityFeePerGas` is set has
/// no counterpart: the type has no such fields.)
void assertTransactionLegacy(LegacyTransaction tx) {
  _assertTo(tx.to);
  final chainId = tx.chainId;
  if (chainId != null) _assertChainId(chainId);
  _assertFeeCap(tx.gasPrice);
}

/// viem's `assertTransactionEIP2930`: a chain id of 0 or below throws
/// [InvalidChainIdError], an invalid `to` [InvalidAddressError], a `gasPrice`
/// above 2^256 - 1 [FeeCapTooHighError].
void assertTransactionEip2930(Eip2930Transaction tx) {
  _assertChainId(tx.chainId);
  _assertTo(tx.to);
  _assertFeeCap(tx.gasPrice);
}

/// viem's `assertTransactionEIP1559`: a chain id of 0 or below throws
/// [InvalidChainIdError], an invalid `to` [InvalidAddressError], a
/// `maxFeePerGas` above 2^256 - 1 [FeeCapTooHighError], a tip above the cap
/// [TipAboveFeeCapError].
void assertTransactionEip1559(Eip1559Transaction tx) {
  _assertFeeFields(
    chainId: tx.chainId,
    to: tx.to,
    maxFeePerGas: tx.maxFeePerGas,
    maxPriorityFeePerGas: tx.maxPriorityFeePerGas,
  );
}

/// viem's `assertTransactionEIP4844`: no blob versioned hash throws
/// [EmptyBlobError], a hash that is not 32 bytes
/// [InvalidVersionedHashSizeError], one whose first byte is not 1
/// [InvalidVersionedHashVersionError]; then the checks of
/// [assertTransactionEip1559].
void assertTransactionEip4844(Eip4844Transaction tx) {
  if (tx.blobVersionedHashes.isEmpty) throw const EmptyBlobError();
  for (final hash in tx.blobVersionedHashes) {
    if (hash.length != 32) {
      throw InvalidVersionedHashSizeError(hash: hash, size: hash.length);
    }
    if (hash[0] != _versionedHashVersionKzg) {
      throw InvalidVersionedHashVersionError(hash: hash, version: hash[0]);
    }
  }
  _assertFeeFields(
    chainId: tx.chainId,
    to: tx.to,
    maxFeePerGas: tx.maxFeePerGas,
    maxPriorityFeePerGas: tx.maxPriorityFeePerGas,
  );
}

/// viem's `assertTransactionEIP7702`: an authorisation whose `address` is
/// invalid throws [InvalidAddressError], one whose chain id is below 0
/// [InvalidChainIdError]; then the checks of [assertTransactionEip1559].
void assertTransactionEip7702(Eip7702Transaction tx) {
  for (final authorization in tx.authorizationList) {
    if (!isAddress(authorization.address)) {
      throw InvalidAddressError(address: authorization.address);
    }
    if (authorization.chainId < BigInt.zero) {
      throw InvalidChainIdError(chainId: authorization.chainId);
    }
  }
  _assertFeeFields(
    chainId: tx.chainId,
    to: tx.to,
    maxFeePerGas: tx.maxFeePerGas,
    maxPriorityFeePerGas: tx.maxPriorityFeePerGas,
  );
}

void _assertFeeFields({
  required BigInt chainId,
  required String? to,
  required BigInt maxFeePerGas,
  required BigInt maxPriorityFeePerGas,
}) {
  _assertChainId(chainId);
  _assertTo(to);
  _assertFeeCap(maxFeePerGas);
  assertTipBelowFeeCap(
    maxPriorityFeePerGas: maxPriorityFeePerGas,
    maxFeePerGas: maxFeePerGas,
  );
}

/// Runs the check of [tx]'s type, the one viem's `serializeTransaction` runs
/// before it encodes.
void assertTransactionEnvelope(TransactionEnvelope tx) {
  switch (tx) {
    case LegacyTransaction():
      assertTransactionLegacy(tx);
    case Eip2930Transaction():
      assertTransactionEip2930(tx);
    case Eip1559Transaction():
      assertTransactionEip1559(tx);
    case Eip4844Transaction():
      assertTransactionEip4844(tx);
    case Eip7702Transaction():
      assertTransactionEip7702(tx);
  }
}
