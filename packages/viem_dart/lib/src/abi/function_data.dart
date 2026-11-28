import 'dart:typed_data';

import '../errors/abi_error.dart';
import '../utils/hex.dart';

import 'abi_item.dart';
import 'abi_parameter.dart';
import 'abi_signature.dart';
import 'decode_parameters.dart';
import 'encode_parameters.dart';

/// Encodes a call to [function] with [args]: the 4-byte function selector
/// followed by the ABI-encoded arguments — ready to send as a
/// transaction's/`eth_call`'s `data`.
Uint8List encodeFunctionData(
  AbiFunction function, [
  List<Object?> args = const [],
]) {
  final selector = abiSelector(function.name, function.inputs);
  final encodedArgs = encodeAbiParameters(function.inputs, args);
  return Uint8List.fromList([...selector, ...encodedArgs]);
}

/// Decodes [data] — the raw return data of a successful call to [function]
/// (no selector prefix; `eth_call` doesn't include one) — into one Dart
/// value per output parameter. Malformed data throws what
/// `decodeAbiParameters` throws, as in viem.
List<Object?> decodeFunctionResult(AbiFunction function, Uint8List data) =>
    decodeAbiParameters(function.outputs, data);

/// Decodes calldata [data] against the functions in [abi] — the inverse of
/// [encodeFunctionData], like viem's `decodeFunctionData`.
///
/// The first function in [abi] whose 4-byte selector matches the start of
/// [data] decides the name; its arguments are decoded from the rest.
/// `args` is `null` for a function without inputs (viem returns `undefined`).
/// Throws [AbiFunctionSignatureNotFoundError] when no function matches, and
/// otherwise what `decodeAbiParameters` throws for the calldata after the
/// selector ([AbiDecodingZeroDataError], [AbiDecodingDataSizeTooSmallError],
/// [PositionOutOfBoundsError], ...): calldata is arbitrary input and only
/// `ViemError`s escape, as in viem.
({String functionName, List<Object?>? args}) decodeFunctionData(
  List<AbiItem> abi,
  Uint8List data,
) {
  final selector = data.length < 4 ? data : data.sublist(0, 4);
  for (final item in abi) {
    if (item is! AbiFunction) continue;
    final expected = abiSelector(item.name, item.inputs);
    if (data.length >= 4 && _sameBytes(expected, selector)) {
      return (
        functionName: item.name,
        args: item.inputs.isEmpty ? null : _decodeArgs(item.inputs, data),
      );
    }
  }
  throw AbiFunctionSignatureNotFoundError(signature: bytesToHex(selector));
}

List<Object?> _decodeArgs(List<AbiParameter> inputs, Uint8List data) =>
    decodeAbiParameters(inputs, data.sublist(4));

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
