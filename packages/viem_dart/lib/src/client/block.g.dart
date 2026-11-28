// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'block.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_Block _$BlockFromJson(Map<String, dynamic> json) => _Block(
  number: const HexBigIntNConverter().fromJson(json['number'] as String?),
  hash: json['hash'] as String?,
  parentHash: json['parentHash'] as String?,
  nonce: json['nonce'] as String?,
  sha3Uncles: json['sha3Uncles'] as String?,
  logsBloom: json['logsBloom'] as String?,
  transactionsRoot: json['transactionsRoot'] as String?,
  stateRoot: json['stateRoot'] as String?,
  receiptsRoot: json['receiptsRoot'] as String?,
  miner: json['miner'] as String?,
  difficulty: const HexBigIntNConverter().fromJson(
    json['difficulty'] as String?,
  ),
  totalDifficulty: const HexBigIntNConverter().fromJson(
    json['totalDifficulty'] as String?,
  ),
  extraData: json['extraData'] as String?,
  size: const HexBigIntNConverter().fromJson(json['size'] as String?),
  gasLimit: const HexBigIntNConverter().fromJson(json['gasLimit'] as String?),
  gasUsed: const HexBigIntNConverter().fromJson(json['gasUsed'] as String?),
  timestamp: const HexBigIntNConverter().fromJson(json['timestamp'] as String?),
  transactions:
      (json['transactions'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const <String>[],
  transactionObjects:
      (json['transactionObjects'] as List<dynamic>?)
          ?.map((e) => Transaction.fromJson(e as Map<String, dynamic>))
          .toList() ??
      const <Transaction>[],
  uncles:
      (json['uncles'] as List<dynamic>?)?.map((e) => e as String).toList() ??
      const <String>[],
  baseFeePerGas: const HexBigIntNConverter().fromJson(
    json['baseFeePerGas'] as String?,
  ),
  mixHash: json['mixHash'] as String?,
  withdrawalsRoot: json['withdrawalsRoot'] as String?,
  blobGasUsed: const HexBigIntNConverter().fromJson(
    json['blobGasUsed'] as String?,
  ),
  excessBlobGas: const HexBigIntNConverter().fromJson(
    json['excessBlobGas'] as String?,
  ),
);

Map<String, dynamic> _$BlockToJson(_Block instance) => <String, dynamic>{
  'number': const HexBigIntNConverter().toJson(instance.number),
  'hash': instance.hash,
  'parentHash': instance.parentHash,
  'nonce': instance.nonce,
  'sha3Uncles': instance.sha3Uncles,
  'logsBloom': instance.logsBloom,
  'transactionsRoot': instance.transactionsRoot,
  'stateRoot': instance.stateRoot,
  'receiptsRoot': instance.receiptsRoot,
  'miner': instance.miner,
  'difficulty': const HexBigIntNConverter().toJson(instance.difficulty),
  'totalDifficulty': const HexBigIntNConverter().toJson(
    instance.totalDifficulty,
  ),
  'extraData': instance.extraData,
  'size': const HexBigIntNConverter().toJson(instance.size),
  'gasLimit': const HexBigIntNConverter().toJson(instance.gasLimit),
  'gasUsed': const HexBigIntNConverter().toJson(instance.gasUsed),
  'timestamp': const HexBigIntNConverter().toJson(instance.timestamp),
  'transactions': instance.transactions,
  'transactionObjects': instance.transactionObjects
      .map((e) => e.toJson())
      .toList(),
  'uncles': instance.uncles,
  'baseFeePerGas': const HexBigIntNConverter().toJson(instance.baseFeePerGas),
  'mixHash': instance.mixHash,
  'withdrawalsRoot': instance.withdrawalsRoot,
  'blobGasUsed': const HexBigIntNConverter().toJson(instance.blobGasUsed),
  'excessBlobGas': const HexBigIntNConverter().toJson(instance.excessBlobGas),
};
