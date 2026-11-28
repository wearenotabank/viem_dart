import 'dart:convert';
import 'dart:typed_data';

import '../errors/abi_error.dart';
import '../errors/cursor_error.dart';
import '../utils/address.dart';
import '../utils/hex.dart';
import 'abi_parameter.dart';
import 'abi_type.dart';

final RegExp _uintTypeRegExp = RegExp(r'^uint\d*$');
final RegExp _intTypeRegExp = RegExp(r'^int\d*$');
final RegExp _fixedBytesTypeRegExp = RegExp(r'^bytes(\d+)$');

/// The most re-reads of a position one decode makes (viem's default
/// `recursiveReadLimit`).
const int _recursiveReadLimit = 8192;

/// The largest offset or length a read can name; a word above it is out of
/// bounds in any input.
const int _maxPosition = 9007199254740991;

/// Decodes ABI-encoded [data] against [params] — the inverse of
/// `encodeAbiParameters`. Returns one Dart value per parameter, positionally
/// (`BigInt` for `uintN`/`intN`, `String` for `address`, `bool` for `bool`,
/// `Uint8List` for `bytes`/`bytesN`, `String` for `string`, `List<Object?>`
/// for arrays, and `List<Object?>` — one entry per component, in order —
/// for tuples).
///
/// [data] is untrusted (call results, logs and calldata come from other
/// parties), so as in viem every read is bounds-checked before it is made and
/// arrays grow element by element: a length the data cannot hold fails at the
/// first element past the end and never allocates by the declared length.
///
/// Throws, all of them `ViemError`s except for an unsupported ABI type:
/// - [AbiDecodingZeroDataError] for empty [data] when [params] is not empty,
///   and [AbiDecodingDataSizeTooSmallError] for fewer than 32 bytes;
/// - [PositionOutOfBoundsError] for a read (an offset, a length, a value)
///   that ends past the end of [data];
/// - [AbiDecodingSizeLimitExceededError] when the decoded `bytes` and `string`
///   values together exceed 32 times the size of [data];
/// - [RecursiveReadLimitExceededError] when more than 8192 reads start at a
///   position that an earlier read of the same decode started at (offsets
///   that share or point back into one tail, a huge array of zero-width
///   elements).
///
/// A `string` that is not valid UTF-8 decodes with U+FFFD in place of each
/// malformed sequence and does not throw, and a leading byte order mark is
/// kept, as with viem's `TextDecoder` (`ignoreBOM: true`).
///
/// Differences from viem: an offset or length above 2^53 - 1 is reported as
/// [PositionOutOfBoundsError] (viem throws `IntegerOutOfRangeError`), a `bool`
/// word other than 0 or 1 is `true` (viem throws `InvalidBytesBooleanError`),
/// and an unsupported ABI type throws a `FormatException` (viem throws
/// `InvalidAbiDecodingTypeError`).
List<Object?> decodeAbiParameters(List<AbiParameter> params, Uint8List data) {
  if (data.isEmpty && params.isNotEmpty) throw const AbiDecodingZeroDataError();
  if (data.isNotEmpty && data.length < 32) {
    throw AbiDecodingDataSizeTooSmallError(
      size: data.length,
      params: params,
      data: bytesToHex(data),
    );
  }
  return _Decoder(data).sequence(params, 0);
}

class _Decoder {
  _Decoder(this.data) : _budgetLimit = data.length * 32;

  final Uint8List data;
  final int _budgetLimit;
  int _budgetUsed = 0;

  /// One bit per position of [data] that a read has started at (viem's
  /// `positionReads`), created on first use.
  Uint8List? _starts;
  int _rereads = 0;

  /// Counts a read that starts at [offset] (viem's `assertReadLimit` and
  /// `_touch`): the first read of a position is free, every later one counts
  /// against [_recursiveReadLimit].
  void _touch(int offset) {
    if (_rereads >= _recursiveReadLimit) {
      throw RecursiveReadLimitExceededError(
        count: _rereads + 1,
        limit: _recursiveReadLimit,
      );
    }
    if (offset < 0 || offset >= data.length) {
      // Nothing is read there (a zero-width element at the end of the data),
      // so no bit records it; counting it keeps the work bounded.
      if (offset >= data.length) _rereads++;
      return;
    }
    final starts = _starts ??= Uint8List((data.length >> 3) + 1);
    final mask = 1 << (offset & 7);
    if (starts[offset >> 3] & mask != 0) {
      _rereads++;
    } else {
      starts[offset >> 3] |= mask;
    }
  }

  /// Checks that [position] lies in the data (viem's `setPosition`, which
  /// runs before the read at that position and reports that position).
  void _assertStart(int position) {
    if (position < 0 || position > data.length - 1) {
      throw PositionOutOfBoundsError(length: data.length, position: position);
    }
  }

  /// The `length` bytes at [offset], after counting the read and checking
  /// that the bytes exist (viem's `assertPosition(offset + length - 1)`).
  Uint8List _read(int offset, int length) {
    _touch(offset);
    final last = offset + length - 1;
    if (offset < 0 || last > data.length - 1) {
      throw PositionOutOfBoundsError(length: data.length, position: last);
    }
    return data.sublist(offset, offset + length);
  }

  BigInt _readUint(int offset) => hexToBigInt(bytesToHex(_read(offset, 32)));

  /// An offset or length word; words above [_maxPosition] are clamped to it,
  /// which no input can satisfy.
  int _readNumber(int offset) {
    final value = _readUint(offset);
    return value > BigInt.from(_maxPosition) ? _maxPosition : value.toInt();
  }

  /// A length of `bytes` or `string` at [offset], and its content.
  Uint8List _readBytes(int offset) {
    _assertStart(offset);
    final length = _readNumber(offset);
    if (length == 0) return Uint8List(0);
    final content = _read(offset + 32, length);
    _budgetUsed += length;
    if (_budgetUsed > _budgetLimit) {
      throw AbiDecodingSizeLimitExceededError(limit: _budgetLimit);
    }
    return content;
  }

  /// Decodes [params] whose heads start at [baseOffset]; [checkStart] makes
  /// each head position be checked first, as viem does inside dynamic tuples.
  List<Object?> sequence(
    List<AbiParameter> params,
    int baseOffset, {
    bool checkStart = false,
  }) {
    final values = <Object?>[];
    var headCursor = 0;
    for (final param in params) {
      if (checkStart) _assertStart(baseOffset + headCursor);
      headCursor += _readHead(param, baseOffset, headCursor, values);
    }
    return values;
  }

  /// Decodes [count] elements of [element] whose heads start at [baseOffset];
  /// returns the list. [checkStart] is as for [sequence].
  List<Object?> elements(
    AbiParameter element,
    int count,
    int baseOffset, {
    required bool checkStart,
  }) {
    final zeroWidth =
        !isDynamicAbiType(element) && staticAbiTypeSize(element) == 0;
    final values = <Object?>[];
    var headCursor = 0;
    for (var i = 0; i < count; i++) {
      if (checkStart) _assertStart(baseOffset + headCursor);
      headCursor += _readHead(element, baseOffset, headCursor, values);
      // Nothing is read for such an element, so a huge count would loop for
      // as long as the declared length; it is charged like a read.
      if (zeroWidth) _touch(baseOffset + headCursor);
    }
    return values;
  }

  /// Decodes the parameter whose head is at `baseOffset + headCursor`, adds it
  /// to [values] and returns the size of its head.
  int _readHead(
    AbiParameter param,
    int baseOffset,
    int headCursor,
    List<Object?> values,
  ) {
    if (isDynamicAbiType(param)) {
      final relativeOffset = _readNumber(baseOffset + headCursor);
      values.add(_value(param, baseOffset + relativeOffset));
      return 32;
    }
    values.add(_value(param, baseOffset + headCursor));
    return staticAbiTypeSize(param);
  }

  Object? _value(AbiParameter param, int offset) {
    final arrayInfo = parseArrayType(param.type);
    if (arrayInfo != null) {
      final elementParam = param.copyWith(type: arrayInfo.elementType);
      if (arrayInfo.fixedLength != null) {
        return elements(
          elementParam,
          arrayInfo.fixedLength!,
          offset,
          checkStart: isDynamicAbiType(elementParam),
        );
      }
      _assertStart(offset);
      final length = _readNumber(offset);
      return elements(elementParam, length, offset + 32, checkStart: true);
    }

    if (param.type == 'tuple') {
      final components = param.components ?? const <AbiParameter>[];
      return sequence(components, offset, checkStart: isDynamicAbiType(param));
    }

    switch (param.type) {
      case 'address':
        return getAddress(bytesToHex(_read(offset, 32).sublist(12)));
      case 'bool':
        return _readUint(offset) != BigInt.zero;
      case 'string':
        return _utf8(_readBytes(offset));
      case 'bytes':
        return _readBytes(offset);
    }

    if (_uintTypeRegExp.hasMatch(param.type)) return _readUint(offset);
    if (_intTypeRegExp.hasMatch(param.type)) {
      return hexToBigInt(bytesToHex(_read(offset, 32)), signed: true);
    }

    final fixedBytesMatch = _fixedBytesTypeRegExp.firstMatch(param.type);
    if (fixedBytesMatch != null) {
      final size = int.parse(fixedBytesMatch.group(1)!);
      return _read(offset, size);
    }

    throw FormatException('Unsupported ABI type `${param.type}`.');
  }
}

/// Decodes [bytes] as UTF-8 with U+FFFD for each malformed sequence, keeping a
/// leading byte order mark (which `utf8.decode` drops).
String _utf8(Uint8List bytes) {
  final text = utf8.decode(bytes, allowMalformed: true);
  final hasBom =
      bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF;
  return hasBom ? '\u{FEFF}$text' : text;
}
