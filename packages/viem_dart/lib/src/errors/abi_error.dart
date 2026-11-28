import '../abi/abi_parameter.dart';
import 'base_error.dart';

/// Thrown decoding ABI-encoded return data that's empty (`0x`) — see
/// [AbiDecodingDataSizeTooSmallError] for data that's merely too short.
class AbiDecodingZeroDataError extends ViemError {
  /// Creates an [AbiDecodingZeroDataError].
  const AbiDecodingZeroDataError()
    : super('Cannot decode zero data ("0x") with ABI parameters.');
}

/// Thrown when decoded hex data is shorter than [params] require.
class AbiDecodingDataSizeTooSmallError extends ViemError {
  /// Creates an [AbiDecodingDataSizeTooSmallError] for [data] of [size]
  /// bytes, too small for [params].
  AbiDecodingDataSizeTooSmallError({
    required this.size,
    required this.params,
    required this.data,
  }) : super(
         'Data size of $size bytes is too small for given parameters.',
         metaMessages: [
           'Params: (${params.map((p) => '${p.type} ${p.name}').join(', ')})',
           'Data:   $data ($size bytes)',
         ],
       );

  final int size;
  final List<AbiParameter> params;
  final String data;
}

/// Thrown when the number of ABI parameters doesn't match the number of
/// values being encoded against them.
class AbiEncodingLengthMismatchError extends ViemError {
  /// Creates an [AbiEncodingLengthMismatchError] reporting [expectedLength]
  /// vs. [givenLength].
  AbiEncodingLengthMismatchError({
    required this.expectedLength,
    required this.givenLength,
  }) : super(
         'ABI encoding params/values length mismatch.',
         metaMessages: [
           'Expected length (params): $expectedLength',
           'Given length (values): $givenLength',
         ],
       );

  final int expectedLength;
  final int givenLength;
}

/// Thrown looking up a function by [functionName] on an ABI that doesn't
/// declare it.
class AbiFunctionNotFoundError extends ViemError {
  /// Creates an [AbiFunctionNotFoundError] for [functionName], or a
  /// generic message if it isn't known.
  AbiFunctionNotFoundError({this.functionName})
    : super(
        functionName != null
            ? 'Function "$functionName" not found on ABI.'
            : 'Function not found on ABI.',
        metaMessages: [
          'Make sure you are using the correct ABI and that the function exists on it.',
        ],
      );

  final String? functionName;
}

/// Thrown when an encoded 4-byte function [signature] matches no function
/// declared on the ABI.
class AbiFunctionSignatureNotFoundError extends ViemError {
  /// Creates an [AbiFunctionSignatureNotFoundError] for the encoded
  /// [signature].
  AbiFunctionSignatureNotFoundError({required this.signature})
    : super(
        'Encoded function signature "$signature" not found on ABI.',
        metaMessages: [
          'Make sure you are using the correct ABI and that the function exists on it.',
          'You can look up the signature here: https://4byte.sourcify.dev/?q=$signature.',
        ],
      );

  final String signature;
}

/// Thrown by `decodeEventLog` when the log's first topic is not the event's
/// signature hash (viem's `AbiEventSignatureNotFoundError`, which viem
/// throws when no event of the ABI matches).
class AbiEventSignatureNotFoundError extends ViemError {
  /// Creates an [AbiEventSignatureNotFoundError] for the log's [signature]
  /// (a `0x`-prefixed topic).
  AbiEventSignatureNotFoundError({required this.signature})
    : super(
        [
          'Encoded event signature "$signature" not found on ABI.',
          'Make sure you are using the correct ABI and that the event exists on it.',
          'You can look up the signature here: https://4byte.sourcify.dev/?q=$signature.',
        ].join('\n'),
      );

  /// The topic that matched no event.
  final String signature;
}

/// Thrown by a strict `decodeEventLog` when a log has fewer topics than the
/// event has indexed parameters (viem's `DecodeLogTopicsMismatch`).
class DecodeLogTopicsMismatchError extends ViemError {
  /// Creates a [DecodeLogTopicsMismatchError] for the indexed [param] that
  /// has no topic in a log of [eventName].
  DecodeLogTopicsMismatchError({required this.eventName, required this.param})
    : super(
        'Expected a topic for indexed event parameter '
        '"${param.name}" on event "$eventName".',
        metaMessages: [
          'Pass `strict: false` to decode a log that does not fit the event.',
        ],
      );

  final String eventName;
  final AbiParameter param;
}

/// Thrown by a strict `decodeEventLog` when a log's data is missing or too
/// short for the event's non-indexed parameters (viem's
/// `DecodeLogDataMismatch`).
class DecodeLogDataMismatchError extends ViemError {
  /// Creates a [DecodeLogDataMismatchError] for [eventName], whose [params]
  /// do not fit [size] bytes of data.
  DecodeLogDataMismatchError({
    required this.eventName,
    required this.params,
    required this.size,
  }) : super(
         'Data size of $size bytes is too small for non-indexed event '
         'parameters of "$eventName".',
         metaMessages: [
           'Params: (${params.map((p) => '${p.type} ${p.name}').join(', ')})',
           'Pass `strict: false` to decode a log that does not fit the event.',
         ],
       );

  final String eventName;
  final List<AbiParameter> params;
  final int size;
}

/// Thrown decoding revert data whose 4-byte [signature] matches no error of
/// the ABI that was given (viem's `AbiErrorSignatureNotFoundError`).
class AbiErrorSignatureNotFoundError extends ViemError {
  /// Creates an [AbiErrorSignatureNotFoundError] for [signature] (a `0x`
  /// prefixed 4-byte selector); [cause] is the error that carried the data.
  AbiErrorSignatureNotFoundError(this.signature, {super.cause})
    : super(
        'Encoded error signature "$signature" not found on ABI.',
        metaMessages: [
          'Make sure you are using the correct ABI and that the error exists on it.',
          'You can look up the decoded signature here: https://4byte.sourcify.dev/?q=$signature.',
        ],
      );

  /// The `0x`-prefixed 4-byte selector that was not found.
  final String signature;
}

/// Thrown by `decodeAbiParameters` when the decoded `bytes` and `string`
/// values together exceed 32 times the size of the input (viem's
/// `AbiDecodingSizeLimitExceededError`), as happens when offsets share or
/// overlap tails.
class AbiDecodingSizeLimitExceededError extends ViemError {
  /// Creates an [AbiDecodingSizeLimitExceededError] for a [limit] in bytes.
  AbiDecodingSizeLimitExceededError({required this.limit})
    : super(
        'Decoded `bytes` and `string` values exceed the size limit of '
        '$limit bytes.',
      );

  /// The limit in bytes.
  final int limit;
}
