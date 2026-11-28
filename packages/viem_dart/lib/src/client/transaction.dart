import 'package:freezed_annotation/freezed_annotation.dart';

import '../transactions/authorization.dart';
import '../utils/hex.dart';
import 'converters.dart';

part 'transaction.freezed.dart';
part 'transaction.g.dart';

/// A transaction, as returned by `eth_getTransactionByHash` /
/// `eth_getBlockByNumber` (when requested with full transaction objects).
///
/// Carries the fields of viem's `formatTransaction` except `typeHex` (the
/// node's raw `type`; [type] is the number) and `blockTimestamp`. Other
/// differences: [type] is an `int` rather than a name, [v] stays the node's
/// hex string rather than a bigint, and [chainId] is a [BigInt]. Unlike
/// viem's formatter, a missing `hash`, `nonce`, `from`, `value`, `gas` or
/// `input` fails the parse instead of reading as `null`.
@freezed
abstract class Transaction with _$Transaction {
  /// Creates a [Transaction] from its raw fields.
  const factory Transaction({
    required String hash,
    @HexIntConverter() required int nonce,
    String? blockHash,
    @HexBigIntNConverter() BigInt? blockNumber,
    @HexIntNConverter() int? transactionIndex,
    required String from,
    String? to,
    @HexBigIntConverter() required BigInt value,
    @HexBigIntConverter() required BigInt gas,
    @HexBigIntNConverter() BigInt? gasPrice,
    @HexBigIntNConverter() BigInt? maxFeePerGas,
    @HexBigIntNConverter() BigInt? maxPriorityFeePerGas,
    required String input,
    @HexIntNConverter() int? type,
    @HexBigIntNConverter() BigInt? chainId,
    String? v,
    String? r,
    String? s,
    List<Object?>? accessList,
    @HexBigIntNConverter() BigInt? maxFeePerBlobGas,
    List<String>? blobVersionedHashes,
    @_AuthorizationListConverter() List<Authorization>? authorizationList,

    /// The signature parity. As in viem, derived from [v] when the node sent
    /// no `yParity`, and `null` for a legacy transaction.
    @JsonKey(readValue: _readYParity) @HexIntNConverter() int? yParity,
  }) = _Transaction;

  /// Parses a `eth_getTransactionByHash` JSON-RPC result.
  factory Transaction.fromJson(Map<String, dynamic> json) =>
      _$TransactionFromJson(json);
}

/// The node's `yParity`, else viem's derivation from `v`; none for a legacy
/// transaction (`type` absent or `0x0`).
Object? _readYParity(Map<dynamic, dynamic> json, String key) {
  final sent = json[key];
  if (sent != null) return sent;
  final type = json['type'] as String?;
  if (type == null || hexToInt(type) == 0) return null;
  final parity = _yParityFromV(json['v'] as String?);
  return parity == null ? null : intToHex(parity);
}

/// viem's derivation of `yParity` from `v` (0/27 -> 0, 1/28 -> 1, EIP-155).
int? _yParityFromV(String? v) {
  if (v == null) return null;
  final value = hexToBigInt(v);
  if (value == BigInt.zero || value == BigInt.from(27)) return 0;
  if (value == BigInt.one || value == BigInt.from(28)) return 1;
  if (value >= BigInt.from(35)) return value.isEven ? 1 : 0;
  return null;
}

/// Reads the `authorizationList` of an EIP-7702 transaction as viem does
/// (`chainId`, `nonce` and `yParity` as numbers); `r` and `s` become [BigInt].
class _AuthorizationListConverter
    implements JsonConverter<List<Authorization>?, List<Object?>?> {
  const _AuthorizationListConverter();

  @override
  List<Authorization>? fromJson(List<Object?>? json) => json?.map((e) {
    final a = e! as Map<String, dynamic>;
    return Authorization(
      chainId: hexToBigInt(a['chainId'] as String),
      address: a['address'] as String,
      nonce: hexToBigInt(a['nonce'] as String),
      yParity: hexToInt(a['yParity'] as String),
      r: hexToBigInt(a['r'] as String),
      s: hexToBigInt(a['s'] as String),
    );
  }).toList();

  @override
  List<Object?>? toJson(List<Authorization>? object) => object
      ?.map(
        (a) => <String, Object?>{
          'chainId': bigIntToHex(a.chainId),
          'address': a.address,
          'nonce': bigIntToHex(a.nonce),
          'yParity': intToHex(a.yParity!),
          'r': bigIntToHex(a.r!),
          's': bigIntToHex(a.s!),
        },
      )
      .toList();
}
