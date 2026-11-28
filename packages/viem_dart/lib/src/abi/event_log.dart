import 'dart:convert';
import 'dart:typed_data';

import '../crypto/keccak.dart';
import '../errors/abi_error.dart';
import '../errors/base_error.dart';
import '../errors/cursor_error.dart';
import '../utils/hex.dart';
import 'abi_item.dart';
import 'abi_parameter.dart';
import 'abi_signature.dart';
import 'abi_type.dart';
import 'decode_parameters.dart';
import 'encode_parameters.dart';

/// Whether [param] is a Solidity "value type" for event-topic encoding
/// purposes (fits directly in a 32-byte topic): `uintN`/`intN`/`address`/
/// `bool`/`bytesN`. Everything else — `string`, `bytes`, any array, and
/// tuples — is stored as `keccak256` of its encoding instead, per
/// Solidity's event-topic rules (a different split than
/// [isDynamicAbiType]'s ABI head/tail classification: a `uint256[3]` is
/// ABI-static but still gets hashed as a topic, since it isn't a scalar).
bool isEventTopicValueType(AbiParameter param) {
  final type = param.type;
  if (type == 'string' || type == 'bytes' || type == 'tuple') return false;
  if (parseArrayType(type) != null) return false;
  return true;
}

/// The bytes of an indexed value's topic; a topic that is not valid hex is a
/// `ViemError`, as viem's `hexToBytes` throws its `BaseError`.
Uint8List _topicBytes(String topic) {
  try {
    return hexToBytes(topic);
  } on FormatException catch (e) {
    throw ViemError('Invalid hex topic "$topic": ${e.message}', cause: e);
  }
}

/// Encodes [event]'s topics array for [args] (keyed by parameter name;
/// omitted indexed parameters become `null`, meaning "match any value" —
/// the standard `eth_getLogs`/`eth_newFilter` topic-filter convention).
///
/// `topics[0]` is the event's signature hash (unless [AbiEvent.anonymous]),
/// followed by one topic per indexed parameter in declaration order. Value
/// types encode directly; everything else (dynamic types, arrays, tuples)
/// encodes as `keccak256` of its standard ABI encoding.
List<String?> encodeEventTopics(
  AbiEvent event, [
  Map<String, Object?> args = const {},
]) {
  final topics = <String?>[];
  if (!event.anonymous) {
    topics.add(_eventSignatureHash(event));
  }
  for (final param in event.inputs.where((p) => p.indexed == true)) {
    if (!args.containsKey(param.name)) {
      topics.add(null);
      continue;
    }
    topics.add(_encodeTopicValue(param, args[param.name]));
  }
  return topics;
}

/// Decodes a log's [topics] and [data] against [event] into a name-keyed
/// map of argument values.
///
/// Indexed value-type parameters decode directly from their topic;
/// indexed dynamic-type parameters (`string`/`bytes`/arrays/tuples) can
/// only recover the `keccak256` hash stored in their topic — the original
/// value isn't retrievable from the log alone — so their entry is that
/// hash as a hex string, not the original value. Non-indexed parameters
/// decode from [data] the same way `decodeAbiParameters` decodes any
/// parameter list.
///
/// A first topic that is not the event's signature hash throws
/// [AbiEventSignatureNotFoundError]. Malformed [data] or topic values throw
/// only `ViemError`s (see `decodeAbiParameters`); [data] that does not fit
/// the event is a [DecodeLogDataMismatchError] when [strict].
///
/// Like viem's `decodeEventLog`, [strict] (the default) throws
/// [DecodeLogTopicsMismatchError] when the log has fewer topics than the
/// event has indexed parameters and [DecodeLogDataMismatchError] when
/// [data] is missing or too short. With `strict: false` such a log is kept
/// instead: an indexed parameter without a topic is read from [data] (ahead
/// of the non-indexed ones), and data that cannot be decoded leaves the
/// arguments it would have supplied out of the result.
Map<String, Object?> decodeEventLog(
  AbiEvent event, {
  required List<String> topics,
  required Uint8List data,
  bool strict = true,
}) {
  final topicOffset = event.anonymous ? 0 : 1;
  if (!event.anonymous &&
      topics.isNotEmpty &&
      topics[0] != _eventSignatureHash(event)) {
    throw AbiEventSignatureNotFoundError(signature: topics[0]);
  }

  final result = <String, Object?>{};
  final missingIndexed = <AbiParameter>[];
  var indexedSeen = 0;
  for (final param in event.inputs) {
    if (param.indexed == true) {
      final topicIndex = topicOffset + indexedSeen;
      indexedSeen++;
      if (topicIndex >= topics.length) {
        if (strict) {
          throw DecodeLogTopicsMismatchError(
            eventName: event.name,
            param: param,
          );
        }
        missingIndexed.add(param);
        continue;
      }
      final topicHex = topics[topicIndex];
      result[param.name] = isEventTopicValueType(param)
          ? decodeAbiParameters([param], _topicBytes(topicHex)).single
          : topicHex;
    }
  }

  final nonIndexedParams = event.inputs
      .where((p) => p.indexed != true)
      .toList();
  // A non-strict decode reads the indexed parameters that had no topic from
  // the data, ahead of the non-indexed ones.
  final dataParams = [...missingIndexed, ...nonIndexedParams];
  if (dataParams.isNotEmpty) {
    if (data.isEmpty) {
      if (strict) {
        throw DecodeLogDataMismatchError(
          eventName: event.name,
          params: dataParams,
          size: 0,
        );
      }
    } else {
      try {
        final decoded = decodeAbiParameters(dataParams, data);
        for (var i = 0; i < dataParams.length; i++) {
          result[dataParams[i].name] = decoded[i];
        }
      } on AbiDecodingDataSizeTooSmallError {
        if (strict) {
          throw DecodeLogDataMismatchError(
            eventName: event.name,
            params: dataParams,
            size: data.length,
          );
        }
      } on PositionOutOfBoundsError {
        if (strict) {
          throw DecodeLogDataMismatchError(
            eventName: event.name,
            params: dataParams,
            size: data.length,
          );
        }
      } on Object {
        if (strict) rethrow;
      }
    }
  }

  return result;
}

String _eventSignatureHash(AbiEvent event) => bytesToHex(
  keccak256(
    Uint8List.fromList(utf8.encode(abiSignature(event.name, event.inputs))),
  ),
);

String _encodeTopicValue(AbiParameter param, Object? value) {
  // viem accepts hex text where this API took raw bytes: `bytesN` takes hex
  // (`bytes32` hashes are usually held as hex), `bytes` takes hex or, as
  // viem's `toBytes` does, any other text as UTF-8.
  if (value is String && param.type.startsWith('bytes')) {
    if (param.type == 'bytes') {
      value = isHex(value)
          ? hexToBytes(value)
          : Uint8List.fromList(utf8.encode(value));
    } else {
      // `hexToBytes` parses each pair with `int.parse`, which accepts a sign,
      // so the text is checked to be hex first (viem rejects non-hex here).
      if (!isHex(value)) {
        throw ArgumentError.value(value, param.name, 'must be hex text');
      }
      value = hexToBytes(value);
    }
  }
  if (isEventTopicValueType(param)) {
    return bytesToHex(encodeAbiParameters([param], [value]));
  }
  if (param.type == 'string') {
    return bytesToHex(
      keccak256(Uint8List.fromList(utf8.encode(value as String))),
    );
  }
  if (param.type == 'bytes') {
    return bytesToHex(keccak256(value as Uint8List));
  }
  return bytesToHex(keccak256(encodeAbiParameters([param], [value])));
}
