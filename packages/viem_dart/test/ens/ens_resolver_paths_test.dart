// Paths of the ENS actions beyond a revert the Universal Resolver reports:
// failures that are not reverts are thrown, the low-level actions throw the
// decoded error, a batching client reads through Multicall3, and
// `getEnsResolver` returns what the node answers.
import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart/chains.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/viem_dart.dart';

typedef _Handler = Future<JsonRpcResponse> Function(JsonRpcRequest request);

class _FnTransport extends Transport {
  _FnTransport(this.handler) : super(const TransportConfig());
  final _Handler handler;
  final List<JsonRpcRequest> seen = [];

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) {
    seen.add(request);
    return handler(request);
  }
}

AbiError _error(String signature) => parseAbiItem(signature) as AbiError;

const _address = '0x1234567890123456789012345678901234567890';

final _resolverNotFound = encodeErrorResult(
  _error('error ResolverNotFound(bytes name)'),
  [
    Uint8List.fromList([3, 0]),
  ],
);

Future<JsonRpcResponse> Function(JsonRpcRequest) _revert(Uint8List data) =>
    (r) async => JsonRpcResponse(
      id: r.id,
      error: JsonRpcErrorPayload(
        code: 3,
        message: 'execution reverted',
        data: bytesToHex(data),
      ),
    );

Future<JsonRpcResponse> Function(JsonRpcRequest) _result(String hex) =>
    (r) async => JsonRpcResponse(id: r.id, result: hex);

PublicClient _client(_Handler handler, {MulticallBatchConfig? batch}) =>
    PublicClient(
      transport: _FnTransport(handler),
      chain: mainnet,
      multicallBatch: batch,
    );

Future<Object?> _caught(Future<Object?> Function() action) async {
  try {
    final value = await action();
    return 'returned: $value';
  } on Object catch (error) {
    return error;
  }
}

void main() {
  group('a real failure is not swallowed into null', () {
    final failures = <String, _Handler>{
      'transport throws (network failure)': (_) async =>
          throw TimeoutException('socket closed'),
      'internal error without data (-32603)': (r) async => JsonRpcResponse(
        id: r.id,
        error: const JsonRpcErrorPayload(code: -32603, message: 'internal'),
      ),
      'header not found (-32000)': (r) async => JsonRpcResponse(
        id: r.id,
        error: const JsonRpcErrorPayload(
          code: -32000,
          message: 'header not found',
        ),
      ),
      'malformed answer 0x1234': _result('0x1234'),
      'empty answer 0x': _result('0x'),
      'revert with ResolverNotFound selector but no arguments': _revert(
        _resolverNotFound.sublist(0, 4),
      ),
      'Error(string) whose reason is "ResolverNotFound"': _revert(
        encodeErrorResult(solidityError, ['ResolverNotFound']),
      ),
    };
    for (final MapEntry(key: label, value: handler) in failures.entries) {
      test('getEnsAddress / getEnsName / getEnsText throw: $label', () async {
        final c = _client(handler);
        for (final run in <Future<Object?> Function()>[
          () => c.getEnsAddress(name: 'a.eth'),
          () => c.getEnsName(address: _address),
          () => c.getEnsText(name: 'a.eth', key: 'url'),
        ]) {
          final error = await _caught(run);
          expect(error, isNot(isA<String>()), reason: '$label: $error');
          expect(isNullUniversalResolverError(error), isFalse);
        }
      });
    }

    test('a 0x answer is a ContractFunctionZeroDataError cause', () async {
      final error = await _caught(
        () => _client(_result('0x')).getEnsAddress(name: 'a.eth'),
      );
      expect(error, isA<ContractFunctionExecutionError>());
      expect(
        (error! as ContractFunctionExecutionError).cause,
        isA<ContractFunctionZeroDataError>(),
      );
    });

    test('a resolver answer that does not decode as addr() throws', () async {
      final resolveFn =
          parseAbiItem(
                'function resolveWithGateways(bytes name, bytes data, '
                'string[] gateways) view returns (bytes, address)',
              )
              as AbiFunction;
      final answer = encodeAbiParameters(resolveFn.outputs, [
        Uint8List.fromList([1, 2, 3]),
        _address,
      ]);
      final error = await _caught(
        () => _client(_result(bytesToHex(answer))).getEnsAddress(name: 'a.eth'),
      );
      expect(error, isNot(isA<String>()), reason: '$error');
    });
  });

  group('the low-level actions throw the decoded error', () {
    test('universalResolverResolve throws with data.errorName', () async {
      final error = await _caught(
        () => _client(
          _revert(_resolverNotFound),
        ).universalResolverResolve(name: 'a.eth', data: Uint8List(4)),
      );
      expect(error, isA<ContractFunctionExecutionError>());
      final reverted =
          (error! as ContractFunctionExecutionError).cause
              as ContractFunctionRevertedError;
      expect(reverted.data?.errorName, 'ResolverNotFound');
      expect(reverted.walk((e) => e is RpcError), isA<RpcError>());
    });

    test('universalResolverReverse throws with data.errorName', () async {
      final error = await _caught(
        () => _client(
          _revert(_resolverNotFound),
        ).universalResolverReverse(address: _address),
      );
      final reverted =
          (error! as ContractFunctionExecutionError).cause
              as ContractFunctionRevertedError;
      expect(reverted.data?.errorName, 'ResolverNotFound');
    });
  });

  group('a batching client (multicallBatch) goes through Multicall3', () {
    final aggregate3 =
        parseAbiItem(
              'function aggregate3((address target, bool allowFailure, '
              'bytes callData)[] calls) returns ((bool success, '
              'bytes returnData)[] returnData)',
            )
            as AbiFunction;
    final textOk = encodeAbiParameters(
      (parseAbiItem(
                'function resolveWithGateways(bytes name, bytes data, '
                'string[] gateways) view returns (bytes, address)',
              )
              as AbiFunction)
          .outputs,
      [
        encodeAbiParameters(
          [const AbiParameter(name: '', type: 'string')],
          ['https://b.example'],
        ),
        _address,
      ],
    );
    final answer = bytesToHex(
      encodeAbiParameters(aggregate3.outputs, [
        [
          [false, _resolverNotFound],
          [true, textOk],
        ],
      ]),
    );

    test('a failed sub-call with ResolverNotFound returns null', () async {
      final transport = _FnTransport(_result(answer));
      final c = PublicClient(
        transport: transport,
        chain: mainnet,
        multicallBatch: const MulticallBatchConfig(),
      );
      final results = await Future.wait([
        c.getEnsText(name: 'a.eth', key: 'url'),
        c.getEnsText(name: 'b.eth', key: 'url'),
      ]);
      expect(results, [null, 'https://b.example']);
      expect(transport.seen, hasLength(1), reason: 'one aggregate3 eth_call');
    });

    test('strict: the failed sub-call throws, decoded', () async {
      final c = _client(_result(answer), batch: const MulticallBatchConfig());
      final results = await Future.wait([
        _caught(() => c.getEnsText(name: 'a.eth', key: 'url', strict: true)),
        _caught(() => c.getEnsText(name: 'b.eth', key: 'url', strict: true)),
      ]);
      final reverted =
          (results[0]! as ContractFunctionExecutionError).cause
              as ContractFunctionRevertedError;
      expect(reverted.data?.errorName, 'ResolverNotFound');
      expect(results[1], 'returned: https://b.example');
    });
  });

  group('getEnsResolver', () {
    final findResolver =
        parseAbiItem(
              'function findResolver(bytes name) view returns '
              '(address, bytes32, uint256)',
            )
            as AbiFunction;
    String answer(String resolver) => bytesToHex(
      encodeAbiParameters(findResolver.outputs, [
        resolver,
        Uint8List(32),
        BigInt.zero,
      ]),
    );

    // viem's getEnsResolver has no null handling and no check for an
    // unregistered name: it returns the first output of findResolver. This
    // pins that behaviour for an answer of the zero address, which a node
    // that does not revert for an unregistered name would send.
    test(
      'returns the zero address the node answered, without throwing',
      () async {
        final zero = '0x${'00' * 20}';
        expect(
          await _client(_result(answer(zero))).getEnsResolver(name: 'a.eth'),
          zero,
        );
      },
    );

    test('returns the resolver the node answered', () async {
      expect(
        await _client(_result(answer(_address))).getEnsResolver(name: 'a.eth'),
        _address,
      );
    });

    test('throws the failure of the read, also for a failed node', () async {
      final error = await _caught(
        () => _client(
          (r) async => JsonRpcResponse(
            id: r.id,
            error: const JsonRpcErrorPayload(code: -32603, message: 'x'),
          ),
        ).getEnsResolver(name: 'a.eth'),
      );
      expect(error, isA<ContractFunctionExecutionError>());
    });
  });

  test('universalResolverErrors cannot be changed by a caller', () {
    expect(
      () => universalResolverErrors.add(universalResolverErrors.first),
      throwsUnsupportedError,
    );
  });
}
