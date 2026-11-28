import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart/chains.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/viem_dart.dart';

/// A node whose `eth_call` reverts with [revertData] (JSON-RPC code 3).
class _RevertingTransport extends Transport {
  _RevertingTransport(this.revertData) : super(const TransportConfig());
  final Uint8List revertData;

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) async =>
      JsonRpcResponse(
        id: request.id,
        error: JsonRpcErrorPayload(
          code: 3,
          message: 'execution reverted',
          data: bytesToHex(revertData),
        ),
      );
}

AbiError _error(String signature) => parseAbiItem(signature) as AbiError;

const _address = '0x1234567890123456789012345678901234567890';

/// Each error of viem's `isNullUniversalResolverError`, with arguments.
final _nullErrors = <String, Uint8List>{
  'HttpError': encodeErrorResult(
    _error('error HttpError(uint16 status, string message)'),
    [BigInt.from(500), 'boom'],
  ),
  'ResolverError': encodeErrorResult(
    _error('error ResolverError(bytes errorData)'),
    [
      Uint8List.fromList([1, 2]),
    ],
  ),
  'ResolverNotContract': encodeErrorResult(
    _error('error ResolverNotContract(bytes name, address resolver)'),
    [
      Uint8List.fromList([3, 0]),
      _address,
    ],
  ),
  'ResolverNotFound': encodeErrorResult(
    _error('error ResolverNotFound(bytes name)'),
    [
      Uint8List.fromList([3, 0]),
    ],
  ),
  'ReverseAddressMismatch': encodeErrorResult(
    _error(
      'error ReverseAddressMismatch(string primary, bytes primaryAddress)',
    ),
    [
      'a.eth',
      Uint8List.fromList([9]),
    ],
  ),
  'UnsupportedResolverProfile': encodeErrorResult(
    _error('error UnsupportedResolverProfile(bytes4 selector)'),
    [
      Uint8List.fromList([1, 2, 3, 4]),
    ],
  ),
};

/// Other Universal Resolver errors viem rethrows.
final _otherErrors = <String, Uint8List>{
  'EmptyAddress': encodeErrorResult(_error('error EmptyAddress()')),
  'InvalidBatchGatewayResponse': encodeErrorResult(
    _error('error InvalidBatchGatewayResponse()'),
  ),
  'DNSEncodingFailed': encodeErrorResult(
    _error('error DNSEncodingFailed(string ens)'),
    ['x'],
  ),
};

PublicClient _client(Uint8List revertData) =>
    PublicClient(transport: _RevertingTransport(revertData), chain: mainnet);

Future<Object?> _caught(Future<Object?> Function() action) async {
  try {
    await action();
  } on Object catch (error) {
    return error;
  }
  return null;
}

void main() {
  final actions = <String, Future<Object?> Function(PublicClient, bool)>{
    'getEnsAddress': (c, strict) =>
        c.getEnsAddress(name: 'a.eth', strict: strict),
    'getEnsName': (c, strict) =>
        c.getEnsName(address: _address, strict: strict),
    'getEnsText': (c, strict) =>
        c.getEnsText(name: 'a.eth', key: 'url', strict: strict),
    'getEnsAvatar': (c, strict) =>
        c.getEnsAvatar(name: 'a.eth', strict: strict),
  };

  for (final MapEntry(key: action, value: run) in actions.entries) {
    group(action, () {
      for (final MapEntry(key: name, value: data) in _nullErrors.entries) {
        test('returns null for $name', () async {
          expect(await run(_client(data), false), isNull);
        });
        test('strict: throws $name as the read\'s error', () async {
          final error = await _caught(() => run(_client(data), true));
          expect(error, isA<ContractFunctionExecutionError>());
          final reverted = (error! as ContractFunctionExecutionError).walk(
            (e) => e is ContractFunctionRevertedError,
          );
          expect(
            (reverted! as ContractFunctionRevertedError).data?.errorName,
            name,
          );
        });
      }
      for (final MapEntry(key: name, value: data) in _otherErrors.entries) {
        test('still throws $name', () async {
          expect(
            await _caught(() => run(_client(data), false)),
            isA<ContractFunctionExecutionError>(),
          );
        });
      }
      test('still throws an unrelated revert', () async {
        final error = await _caught(
          () => run(_client(encodeErrorResult(solidityError, ['nope'])), false),
        );
        expect(error, isA<ContractFunctionExecutionError>());
      });
    });
  }

  group('getEnsResolver', () {
    test('throws for a reverting resolver lookup, as viem does', () async {
      final error = await _caught(
        () => _client(
          _nullErrors['ResolverNotFound']!,
        ).getEnsResolver(name: 'a.eth'),
      );
      expect(error, isA<ContractFunctionExecutionError>());
      final reverted = (error! as ContractFunctionExecutionError).cause;
      expect(reverted, isA<ContractFunctionRevertedError>());
      // viem passes no errors for findResolver: only the selector is known.
      expect((reverted as ContractFunctionRevertedError).data, isNull);
      expect(reverted.signature, isNotNull);
    });
  });

  group('isNullUniversalResolverError', () {
    test('is false for an error that is not a ViemError', () {
      expect(isNullUniversalResolverError(StateError('x')), isFalse);
    });
    test('is false for a ViemError without a revert in its chain', () {
      expect(isNullUniversalResolverError(ViemError('x')), isFalse);
    });
  });
}
