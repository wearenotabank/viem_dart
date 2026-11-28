import 'package:freezed_annotation/freezed_annotation.dart';

import 'converters.dart';
import 'transaction.dart';

part 'block.freezed.dart';
part 'block.g.dart';

/// A block, as returned by `eth_getBlockByNumber`/`eth_getBlockByHash`.
///
/// `transactions` always lists the transaction hashes. When the block was
/// requested with `includeTransactions: true` the node sends full
/// transaction objects, and [transactionObjects] holds them, parsed as
/// [Transaction], in the same order (empty when only hashes were sent).
/// Difference from viem: there, `transactions` itself is a list of hashes or
/// a list of transaction objects depending on the flag; Dart keeps
/// `transactions` typed as `List<String>` and puts the objects in
/// [transactionObjects]. As in viem's formatter, an element that is a string
/// counts as a hash and an element that is an object as a transaction, so a
/// mixed list parses too.
///
/// The transaction objects are parsed strictly by [Transaction.fromJson]:
/// unlike viem's formatter, a malformed object (no `hash`, `nonce`, `from`,
/// `value`, `gas` or `input`) fails the whole block parse. A missing `hash`
/// throws a [FormatException] naming the index. [Transaction] omits viem's
/// `typeHex` and `blockTimestamp` (see there).
///
/// `fromJson` keeps `transactions` and [transactionObjects] in step; the
/// constructor and `copyWith` do not.
///
/// Like viem's block formatter, every field a node may leave out is
/// optional here: a missing field reads as `null` (and a missing
/// `transactions` list as empty) instead of failing the parse.
@freezed
abstract class Block with _$Block {
  /// Creates a [Block] from its raw fields.
  const factory Block({
    @HexBigIntNConverter() BigInt? number,
    String? hash,
    String? parentHash,
    String? nonce,
    String? sha3Uncles,
    String? logsBloom,
    String? transactionsRoot,
    String? stateRoot,
    String? receiptsRoot,
    String? miner,
    @HexBigIntNConverter() BigInt? difficulty,
    @HexBigIntNConverter() BigInt? totalDifficulty,
    String? extraData,
    @HexBigIntNConverter() BigInt? size,
    @HexBigIntNConverter() BigInt? gasLimit,
    @HexBigIntNConverter() BigInt? gasUsed,
    @HexBigIntNConverter() BigInt? timestamp,
    @Default(<String>[]) List<String> transactions,
    @Default(<Transaction>[]) List<Transaction> transactionObjects,
    @Default(<String>[]) List<String> uncles,
    @HexBigIntNConverter() BigInt? baseFeePerGas,
    String? mixHash,
    String? withdrawalsRoot,

    /// EIP-4844 blob gas used by the block (`blobGasUsed`); `null` when the
    /// node does not send it (before Cancun; viem: `undefined`).
    @HexBigIntNConverter() BigInt? blobGasUsed,

    /// EIP-4844 excess blob gas of the block (`excessBlobGas`, as viem's
    /// `formatBlock` reads it); `null` when the node does not send it (before
    /// Cancun; viem: `undefined`).
    @HexBigIntNConverter() BigInt? excessBlobGas,
  }) = _Block;

  /// Parses a `eth_getBlockBy*` JSON-RPC result, with `transactions` as
  /// hashes or as full transaction objects (see [transactionObjects]).
  factory Block.fromJson(Map<String, dynamic> json) =>
      _$BlockFromJson(_splitTransactions(json));
}

/// Splits a `transactions` list of hashes and/or full objects into the
/// `transactions` hashes and the `transactionObjects` of [Block].
Map<String, dynamic> _splitTransactions(Map<String, dynamic> json) {
  final raw = json['transactions'];
  if (raw is! List || !raw.any((e) => e is Map)) return json;
  final hashes = <String>[];
  final objects = <Map<String, dynamic>>[];
  for (var i = 0; i < raw.length; i++) {
    final element = raw[i];
    if (element is Map) {
      final tx = Map<String, dynamic>.from(element);
      final hash = tx['hash'];
      if (hash is! String) {
        throw FormatException(
          'Transaction object at index $i of a block has no `hash`.',
        );
      }
      objects.add(tx);
      hashes.add(hash);
    } else {
      hashes.add(element as String);
    }
  }
  return {...json, 'transactions': hashes, 'transactionObjects': objects};
}
