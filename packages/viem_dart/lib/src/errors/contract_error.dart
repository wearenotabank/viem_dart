import 'dart:convert';
import 'dart:typed_data';

import '../abi/abi_item.dart';
import '../abi/abi_parameter.dart';
import '../abi/error_result.dart';
import '../chain/chain.dart';
import '../utils/hex.dart';
import '../utils/units.dart';
import 'abi_error.dart';
import 'base_error.dart';
import 'pretty_print.dart';

/// Thrown when an `eth_call` fails (viem's `CallExecutionError`): wraps the
/// failure as [cause] and shows the arguments of the call. [cause] is an
/// [ExecutionRevertedError] when the node reports a revert, and the original
/// error (an `RpcError`, a transport error) otherwise.
///
/// viem also shows the account, the fee fields, the nonce and the state
/// override; this port shows what `call` takes: [from], [to], [value],
/// [data] and [gas]. The value is shown in the native currency of [chain]
/// (`ETH` without a chain or a symbol), as viem does with the chain of the
/// client.
class CallExecutionError extends ViemError {
  /// Creates a [CallExecutionError] around [cause] for a call with the given
  /// arguments.
  CallExecutionError({
    required Object cause,
    this.from,
    this.to,
    this.value,
    this.data,
    this.gas,
    this.chain,
  }) : super(
         cause is ViemError ? cause.shortMessage : '$cause',
         metaMessages: [
           if (cause is ViemError && cause.metaMessages.isNotEmpty) ...[
             ...cause.metaMessages,
             ' ',
           ],
           'Raw Call Arguments:',
           prettyPrint({
             'from': from,
             'to': to,
             'value': value == null
                 ? null
                 : '${formatEther(value)} '
                       '${_nativeSymbol(chain)}',
             'data': data,
             'gas': gas,
           }),
         ],
         cause: cause,
       );

  /// The sender the call was made from, if given.
  final String? from;

  /// The address the call was sent to.
  final String? to;

  /// The value sent with the call, if given.
  final BigInt? value;

  /// The call data, if given.
  final String? data;

  /// The gas limit of the call, if given.
  final BigInt? gas;

  /// The chain of the client that made the call, if it has one; it names the
  /// currency of [value].
  final Chain? chain;
}

/// The chain's native-currency symbol, `ETH` when there is none or it is
/// empty (viem: `chain?.nativeCurrency?.symbol || 'ETH'`).
String _nativeSymbol(Chain? chain) {
  final symbol = chain?.nativeCurrency.symbol;
  return symbol == null || symbol.isEmpty ? 'ETH' : symbol;
}

/// Thrown when a contract call ([functionName]) returns empty data
/// (`0x`) — typically meaning the function or the contract itself
/// doesn't exist at the target address (viem's
/// `ContractFunctionZeroDataError`).
class ContractFunctionZeroDataError extends ViemError {
  /// Creates a [ContractFunctionZeroDataError] for [functionName].
  ContractFunctionZeroDataError({required this.functionName, super.cause})
    : super(
        'The contract function "$functionName" returned no data ("0x").',
        metaMessages: [
          'This could be due to any of the following:',
          '  - The contract does not have the function "$functionName",',
          '  - The parameters passed to the contract function may be invalid, or',
          '  - The address is not a contract.',
        ],
      );

  final String functionName;
}

/// Thrown when a contract call ([functionName]) reverts (viem's
/// `ContractFunctionRevertedError`).
///
/// The revert data ([raw]) is decoded against the ABI's custom errors and
/// Solidity's built-in `Error(string)` and `Panic(uint256)`: [data] holds the
/// decoded error, and [reason] the revert string, the description of the
/// panic code, or, when the node sent no data, the node's own message. When
/// the data matches none of the errors, [signature] is its selector and the
/// message says so.
///
/// For data that matches no error the cause is an
/// [AbiErrorSignatureNotFoundError] whose own cause is the given one, as in
/// viem, so `walk` reaches both.
///
/// When the data matches an error but its arguments fail to decode, the
/// decoding error is the cause and [cause] is dropped, as in viem (so `walk`
/// no longer reaches the node's error, nor the call's error above it);
/// [shortMessage] and [metaMessages] show no trace of it, and `toString()`
/// names it as the cause.
///
/// Difference from viem: it takes only the errors to decode with (`errors`),
/// not the whole ABI.
class ContractFunctionRevertedError extends ViemError {
  /// Creates a [ContractFunctionRevertedError] for [functionName] from the
  /// revert data [raw] (`null` or empty when the node sent none), decoded
  /// against [errors]. [message] is the node's message, used as the reason
  /// when there is no [raw] data. [cause] is the error that was caught.
  factory ContractFunctionRevertedError({
    required String functionName,
    List<AbiError> errors = const [],
    Uint8List? raw,
    String? message,
    Object? cause,
  }) {
    Object? decodeFailure;
    DecodedRevert? decoded;
    String? reason;
    var metaMessages = <String>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        decoded = decodeRevertData(errors, raw, cause: cause);
        final args = decoded.args;
        if (decoded.errorName == 'Error' && args.firstOrNull is String) {
          reason = args.first as String;
        } else if (decoded.errorName == 'Panic' && args.firstOrNull is BigInt) {
          reason = panicReasons[(args.first as BigInt).toInt()];
        } else {
          final formatted = _formatArgs(decoded.abiItem.inputs, args);
          metaMessages = [
            'Error: ${_formatItem(decoded.abiItem.name, decoded.abiItem.inputs)}',
            if (formatted != '()')
              '       ${' ' * decoded.errorName.length}$formatted',
          ];
        }
      } on Object catch (error) {
        decodeFailure = error;
      }
    } else if (message != null && message.isNotEmpty) {
      reason = message;
    }

    String? signature;
    if (decodeFailure is AbiErrorSignatureNotFoundError) {
      signature = decodeFailure.signature;
      metaMessages = [
        'Unable to decode signature "$signature" as it was not found on the '
            'provided ABI.',
        'Make sure you are using the correct ABI and that the error exists '
            'on it.',
        'You can look up the decoded signature here: '
            'https://4byte.sourcify.dev/?q=$signature.',
      ];
    }

    final shortMessage =
        (reason != null &&
                reason.isNotEmpty &&
                reason != 'execution reverted') ||
            signature != null
        ? 'The contract function "$functionName" reverted with the following '
              '${signature != null ? 'signature' : 'reason'}:\n'
              '${(reason != null && reason.isNotEmpty) ? reason : signature}'
        : 'The contract function "$functionName" reverted.';
    return ContractFunctionRevertedError._(
      shortMessage,
      metaMessages,
      functionName: functionName,
      raw: raw,
      reason: reason,
      signature: signature,
      data: decoded,
      // As in viem, a failed decoding is the cause (for an unmatched selector
      // the call's error is below it, for other failures it is dropped).
      cause: decodeFailure ?? cause,
    );
  }

  const ContractFunctionRevertedError._(
    super.shortMessage,
    List<String> metaMessages, {
    required this.functionName,
    required this.raw,
    required this.reason,
    required this.signature,
    required this.data,
    super.cause,
  }) : super(metaMessages: metaMessages);

  final String functionName;

  /// The revert data as the node returned it, if it sent any (empty for a
  /// bare `revert()`).
  final Uint8List? raw;

  /// The revert string, the description of a panic code, or the node's
  /// message when it sent no revert data; `null` for a custom error.
  final String? reason;

  /// The `0x`-prefixed selector of revert data that matched no error of the
  /// ABI, otherwise `null`.
  final String? signature;

  /// The revert data decoded against the ABI's errors, if it matched one.
  final DecodedRevert? data;
}

/// Wraps any error raised while executing/reading a contract function
/// ([functionName] on [contractAddress]), adding call context to
/// whatever lower-level error ([cause]) triggered it (e.g. a
/// [CallExecutionError], or a [ContractFunctionRevertedError] /
/// [ContractFunctionZeroDataError]); viem's `ContractFunctionExecutionError`.
class ContractFunctionExecutionError extends ViemError {
  /// Creates a [ContractFunctionExecutionError] wrapping [cause] with call
  /// context for [functionName]. [abi], when given, is the function, so the
  /// message shows its signature.
  ContractFunctionExecutionError({
    required this.functionName,
    required Object cause,
    this.contractAddress,
    this.args,
    this.abi,
    this.sender,
  }) : super(
         cause is ViemError && cause.shortMessage.isNotEmpty
             ? cause.shortMessage
             : 'An unknown error occurred while executing the contract '
                   'function "$functionName".',
         metaMessages: [
           if (cause is ViemError && cause.metaMessages.isNotEmpty) ...[
             ...cause.metaMessages,
             ' ',
           ],
           'Contract Call:',
           prettyPrint({
             'address': contractAddress,
             'function': abi == null ? null : _formatItem(abi.name, abi.inputs),
             'args': _callArgs(functionName, abi, args),
             'sender': sender,
           }),
         ],
         cause: cause,
       );

  final String functionName;
  final String? contractAddress;
  final List<Object?>? args;

  /// The function that was called, when known.
  final AbiFunction? abi;

  /// The account the call was made from, if given.
  final String? sender;
}

/// The `args` line of the `Contract Call:` block: viem's
/// `formatAbiItemWithArgs`, padded under the function name, and none for a
/// function without inputs. Without [abi] the arguments are formatted
/// without their parameters (viem prints no `function:` or `args:` line when
/// the ABI item is not found).
String? _callArgs(String functionName, AbiFunction? abi, List<Object?>? args) {
  final formatted = abi == null
      ? args == null || args.isEmpty
            ? '()'
            : '(${args.map((a) => _formatArg(a, null)).join(', ')})'
      : _formatArgs(abi.inputs, args ?? const []);
  return formatted == '()' ? null : '${' ' * functionName.length}$formatted';
}

/// `name(type name, ...)`, viem's `formatAbiItem` with names: a tuple is
/// printed as its components (`(uint256 a, address b)`, then the array
/// suffix), without a name of its own.
String _formatItem(String name, List<AbiParameter> inputs) =>
    '$name(${_formatParams(inputs)})';

String _formatParams(List<AbiParameter> params) =>
    params.map(_formatParam).join(', ');

String _formatParam(AbiParameter p) {
  if (p.type.startsWith('tuple')) {
    return '(${_formatParams(p.components ?? const [])})'
        '${p.type.substring('tuple'.length)}';
  }
  return p.name.isEmpty ? p.type : '${p.type} ${p.name}';
}

/// `(a, b)`, viem's `formatAbiItemWithArgs` without names: one entry per
/// parameter of [inputs] (`undefined` where [args] has none, as in viem).
String _formatArgs(List<AbiParameter> inputs, List<Object?> args) =>
    '(${[for (var i = 0; i < inputs.length; i++) _formatArg(i < args.length ? args[i] : _missing, inputs[i])].join(', ')})';

const Object _missing = Object();

/// viem prints an argument that is an object as `JSON.stringify` does, with
/// bigints as strings, and anything else as it is. A list, a map or `null`
/// is such an object; bytes are a hex string.
String _formatArg(Object? arg, AbiParameter? param) {
  if (identical(arg, _missing)) return 'undefined';
  return switch (arg) {
    Uint8List() => bytesToHex(arg),
    List() || Map() || null => _json(arg, param),
    _ => '$arg',
  };
}

/// Integers of 48 bits or fewer print as numbers and larger ones as strings,
/// as viem's decoder returns them.
///
/// Difference from viem: a tuple is a `List` here, where viem's decoder
/// gives an object when every component has a name. A list for a tuple whose
/// components are all named is printed as that object, as a decoded value
/// is in viem.
String _json(Object? value, AbiParameter? param) {
  switch (value) {
    case null:
      return 'null';
    case BigInt():
      // viem's decoder gives a number for `uint8` to `uint48` (and the
      // signed ones), which `JSON.stringify` prints unquoted.
      final bits = RegExp(r'^u?int(\d+)$').firstMatch(param?.type ?? '');
      final small = bits != null && int.parse(bits.group(1)!) <= 48;
      return small ? value.toString() : jsonEncode(value.toString());
    case Uint8List():
      return jsonEncode(bytesToHex(value));
    case List():
      final type = param?.type ?? '';
      if (type == 'tuple') {
        final components = param!.components ?? const <AbiParameter>[];
        if (components.isNotEmpty &&
            components.length == value.length &&
            components.every((c) => c.name.isNotEmpty)) {
          return '{${[for (var i = 0; i < value.length; i++) '${jsonEncode(components[i].name)}:${_json(value[i], components[i])}'].join(',')}}';
        }
        return '[${[for (var i = 0; i < value.length; i++) _json(value[i], i < (param.components?.length ?? 0) ? param.components![i] : null)].join(',')}]';
      }
      final element = param != null && type.endsWith(']')
          ? param.copyWith(type: type.substring(0, type.lastIndexOf('[')))
          : null;
      return '[${value.map((e) => _json(e, element)).join(',')}]';
    case Map():
      return '{${value.entries.map((e) => '${jsonEncode('${e.key}')}:${_json(e.value, null)}').join(',')}}';
    case String() || num() || bool():
      return jsonEncode(value);
    default:
      return jsonEncode('$value');
  }
}
