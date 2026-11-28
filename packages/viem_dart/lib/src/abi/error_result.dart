import 'dart:typed_data';

import '../errors/abi_error.dart';
import '../utils/hex.dart';
import 'abi_item.dart';
import 'abi_parameter.dart';
import 'abi_signature.dart';
import 'decode_parameters.dart';
import 'encode_parameters.dart';

/// Encodes [error] with [args] the same way a contract's revert data is
/// shaped: the error's 4-byte selector followed by its ABI-encoded
/// arguments.
Uint8List encodeErrorResult(AbiError error, [List<Object?> args = const []]) {
  final selector = abiSelector(error.name, error.inputs);
  final encodedArgs = encodeAbiParameters(error.inputs, args);
  return Uint8List.fromList([...selector, ...encodedArgs]);
}

/// Decodes revert [data] for [error] — unlike `decodeFunctionResult`, this
/// expects (and strips) the 4-byte error selector prefix, since revert data
/// always carries it (a contract can revert with any of several distinct
/// custom errors, so the selector is what tells you which one, and thus how
/// to decode the rest).
List<Object?> decodeErrorResult(AbiError error, Uint8List data) {
  final selector = abiSelector(error.name, error.inputs);
  if (data.length < 4 ||
      data[0] != selector[0] ||
      data[1] != selector[1] ||
      data[2] != selector[2] ||
      data[3] != selector[3]) {
    throw const FormatException(
      'Revert data does not match this error\'s selector.',
    );
  }
  return decodeAbiParameters(error.inputs, data.sublist(4));
}

/// Solidity's built-in `Error(string)` (what `require(cond, "reason")` and
/// `revert("reason")` revert with), which viem decodes without the ABI
/// listing it.
const AbiError solidityError = AbiError(
  name: 'Error',
  inputs: [AbiParameter(name: 'message', type: 'string')],
);

/// Solidity's built-in `Panic(uint256)` (a failed `assert`, an overflow, a
/// division by zero, ...), which viem decodes without the ABI listing it.
const AbiError solidityPanic = AbiError(
  name: 'Panic',
  inputs: [AbiParameter(name: 'reason', type: 'uint256')],
);

/// Descriptions of the `Panic(uint256)` codes, from viem's `panicReasons`.
const Map<int, String> panicReasons = {
  1: 'An `assert` condition failed.',
  17: 'Arithmetic operation resulted in underflow or overflow.',
  18: 'Division or modulo by zero (e.g. `5 / 0` or `23 % 0`).',
  33: 'Attempted to convert to an invalid type.',
  34: 'Attempted to access a storage byte array that is incorrectly encoded.',
  49: 'Performed `.pop()` on an empty array',
  50: 'Array index is out of bounds.',
  65: 'Allocated too much memory or created an array which is too large.',
  81: 'Attempted to call a zero-initialized variable of internal function type.',
};

/// A revert decoded by [decodeRevertData]: the matching [abiItem], its
/// [errorName] and the decoded [args].
class DecodedRevert {
  /// Creates a [DecodedRevert].
  const DecodedRevert({
    required this.abiItem,
    required this.errorName,
    required this.args,
  });

  /// The error the revert data matched.
  final AbiError abiItem;

  /// The name of [abiItem] (`Error` and `Panic` for the built-in ones).
  final String errorName;

  /// The decoded arguments, in order.
  final List<Object?> args;
}

/// Decodes revert [data] against [errors] and Solidity's built-in `Error`
/// and `Panic`, as viem's `decodeErrorResult` does with an ABI: the first
/// error whose selector matches the first 4 bytes decides how the rest is
/// read. Throws [AbiErrorSignatureNotFoundError] when none matches (also for
/// data shorter than a selector), with [cause] (the error that carried the
/// data) as its cause; the decoding error of the arguments is thrown as it
/// is.
DecodedRevert decodeRevertData(
  List<AbiError> errors,
  Uint8List data, {
  Object? cause,
}) {
  final signature = bytesToHex(data.length < 4 ? data : data.sublist(0, 4));
  for (final error in [...errors, solidityError, solidityPanic]) {
    if (data.length >= 4 &&
        bytesToHex(abiSelector(error.name, error.inputs)) == signature) {
      return DecodedRevert(
        abiItem: error,
        errorName: error.name,
        args: decodeErrorResult(error, data),
      );
    }
  }
  throw AbiErrorSignatureNotFoundError(signature, cause: cause);
}
