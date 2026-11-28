import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/viem_dart.dart';

void main() {
  group('ContractFunctionZeroDataError', () {
    test('mentions the function name and possible causes', () {
      final error = ContractFunctionZeroDataError(functionName: 'balanceOf');
      expect(error.shortMessage, contains('"balanceOf"'));
      expect(error.metaMessages, isNotEmpty);
    });
  });

  group('ContractFunctionRevertedError', () {
    final nope =
        parseAbiItem('error Nope(uint256 code, bytes32 tag)') as AbiError;
    final errorString = Uint8List.fromList([
      0x08, 0xc3, 0x79, 0xa0, //
      ...encodeAbiParameters(
        const [AbiParameter(name: '', type: 'string')],
        ['insufficient balance'],
      ),
    ]);

    test('uses the node message as the reason when there is no data', () {
      final error = ContractFunctionRevertedError(
        functionName: 'transfer',
        message: 'out of gas',
      );
      expect(error.reason, 'out of gas');
      expect(
        error.shortMessage,
        'The contract function "transfer" reverted with the following '
        'reason:\nout of gas',
      );
    });

    test('a bare "execution reverted" gives the generic message', () {
      final error = ContractFunctionRevertedError(
        functionName: 'transfer',
        message: 'execution reverted',
        raw: Uint8List(0),
      );
      expect(error.shortMessage, 'The contract function "transfer" reverted.');
      expect(error.raw, isEmpty);
    });

    test('decodes Error(string) without the ABI listing it', () {
      final error = ContractFunctionRevertedError(
        functionName: 'transfer',
        raw: errorString,
      );
      expect(error.reason, 'insufficient balance');
      expect(error.data!.errorName, 'Error');
      expect(error.raw, errorString);
      expect(error.signature, isNull);
    });

    test('describes a Panic code, and has no reason for an unknown one', () {
      Uint8List panic(int code) => Uint8List.fromList([
        0x4e, 0x48, 0x7b, 0x71, //
        ...encodeAbiParameters(
          const [AbiParameter(name: '', type: 'uint256')],
          [BigInt.from(code)],
        ),
      ]);
      final overflow = ContractFunctionRevertedError(
        functionName: 'f',
        raw: panic(0x11),
      );
      expect(overflow.reason, contains('underflow or overflow'));
      expect(overflow.data!.errorName, 'Panic');
      final unknown = ContractFunctionRevertedError(
        functionName: 'f',
        raw: panic(0x99),
      );
      expect(unknown.reason, isNull);
      expect(unknown.shortMessage, 'The contract function "f" reverted.');
    });

    test('decodes a custom error of the ABI and prints it', () {
      final raw = encodeErrorResult(nope, [BigInt.from(42), Uint8List(32)]);
      final error = ContractFunctionRevertedError(
        functionName: 'f',
        errors: [nope],
        raw: raw,
      );
      expect(error.data!.errorName, 'Nope');
      expect(error.data!.args.first, BigInt.from(42));
      expect(error.reason, isNull);
      expect(error.shortMessage, 'The contract function "f" reverted.');
      expect(
        error.metaMessages.first,
        'Error: Nope(uint256 code, bytes32 tag)',
      );
      expect(error.metaMessages.last, contains('(42, 0x00'));
    });

    test('a custom error missing from the ABI gives its signature', () {
      final raw = encodeErrorResult(nope, [BigInt.from(42), Uint8List(32)]);
      final error = ContractFunctionRevertedError(functionName: 'f', raw: raw);
      final signature = bytesToHex(raw.sublist(0, 4));
      expect(error.signature, signature);
      expect(error.data, isNull);
      expect(error.cause, isA<AbiErrorSignatureNotFoundError>());
      expect(
        error.shortMessage,
        'The contract function "f" reverted with the following signature:\n'
        '$signature',
      );
      expect(
        error.metaMessages.first,
        contains('not found on the provided ABI'),
      );
    });

    test(
      'an unmatched selector is the cause, with the given cause below it',
      () {
        final cause = StateError('the call');
        final error = ContractFunctionRevertedError(
          functionName: 'f',
          raw: Uint8List.fromList([1, 2, 3, 4, 5]),
          cause: cause,
        );
        expect(error.signature, '0x01020304');
        final notFound = error.cause as AbiErrorSignatureNotFoundError;
        expect(notFound.cause, same(cause));
        expect(error.walk((e) => e is StateError), same(cause));
      },
    );

    test('the decoding error is the cause when the arguments do not decode, '
        'as in viem', () {
      final cause = StateError('the call');
      final raw = Uint8List.fromList([...errorString.sublist(0, 4), 1]);
      final error = ContractFunctionRevertedError(
        functionName: 'f',
        raw: raw,
        cause: cause,
      );
      expect(error.cause, isA<AbiDecodingDataSizeTooSmallError>());
      expect(error.walk((e) => e is StateError), isNull);
    });

    test('integers of 48 bits or fewer inside a tuple or array print as '
        'numbers, larger ones as strings, as viem', () {
      final e =
          parseAbiItem(
                'error E((uint8 x, uint256 y, int32 s, uint48 m, uint56 w) p, '
                'uint16 z, uint8[] xs, int64[] ys)',
              )
              as AbiError;
      final raw = encodeErrorResult(e, [
        [
          BigInt.one,
          BigInt.two,
          BigInt.from(-3),
          BigInt.from(4),
          BigInt.from(5),
        ],
        BigInt.from(3),
        [BigInt.one, BigInt.two],
        [BigInt.from(-1)],
      ]);
      final error = ContractFunctionRevertedError(
        functionName: 'f',
        errors: [e],
        raw: raw,
      );
      expect(error.metaMessages, [
        'Error: E((uint8 x, uint256 y, int32 s, uint48 m, uint56 w), uint16 z, '
            'uint8[] xs, int64[] ys)',
        '        ({"x":1,"y":"2","s":-3,"m":4,"w":"5"}, 3, [1,2], ["-1"])',
      ]);
    });

    test('data that matches an error but does not decode keeps the cause', () {
      final raw = Uint8List.fromList([...errorString.sublist(0, 4), 1]);
      final error = ContractFunctionRevertedError(functionName: 'f', raw: raw);
      expect(error.reason, isNull);
      expect(error.raw, raw);
      expect(error.cause, isNotNull);
      expect(error.shortMessage, 'The contract function "f" reverted.');
    });
  });

  group(
    'ContractFunctionRevertedError with an ABI that lists the built-ins',
    () {
      Uint8List selectorAnd(List<int> selector, AbiParameter p, Object v) =>
          Uint8List.fromList([
            ...selector,
            ...encodeAbiParameters([p], [v]),
          ]);

      test('keeps the reason of Error(string)', () {
        final listed = parseAbiItem('error Error(string reason)') as AbiError;
        final error = ContractFunctionRevertedError(
          functionName: 'f',
          errors: [listed],
          raw: selectorAnd(
            [0x08, 0xc3, 0x79, 0xa0],
            const AbiParameter(name: '', type: 'string'),
            'boom',
          ),
        );
        expect(error.reason, 'boom');
        expect(
          error.shortMessage,
          'The contract function "f" reverted with the following reason:\nboom',
        );
        expect(error.metaMessages, isEmpty);
      });

      test('keeps the description of Panic(uint256)', () {
        final listed = parseAbiItem('error Panic(uint256 code)') as AbiError;
        final error = ContractFunctionRevertedError(
          functionName: 'f',
          errors: [listed],
          raw: selectorAnd(
            [0x4e, 0x48, 0x7b, 0x71],
            const AbiParameter(name: '', type: 'uint256'),
            BigInt.from(0x11),
          ),
        );
        expect(error.reason, panicReasons[0x11]);
      });
    },
  );

  group('ContractFunctionExecutionError', () {
    final transfer =
        parseAbiItem('function transfer(address to, uint256 amount)')
            as AbiFunction;
    test('wraps a ViemError cause, reusing its short message', () {
      final cause = ContractFunctionRevertedError(
        functionName: 'transfer',
        message: 'insufficient balance',
      );
      final error = ContractFunctionExecutionError(
        functionName: 'transfer',
        cause: cause,
        contractAddress: '0xabc',
        args: const [1, 2],
        sender: '0xdef',
        abi: transfer,
      );
      expect(error.shortMessage, cause.shortMessage);
      expect(error.cause, cause);
      expect(error.sender, '0xdef');
      expect(
        error.metaMessages.last,
        '  address:   0xabc\n'
        '  function:  transfer(address to, uint256 amount)\n'
        '  args:              (1, 2)\n'
        '  sender:    0xdef',
      );
      expect(error.metaMessages, contains('Contract Call:'));
    });

    test('prints a tuple input with the names of its components', () {
      final f =
          parseAbiItem(
                'function f((uint256 a, address b) p, (uint8 x, bool y)[] q, '
                'uint256 n)',
              )
              as AbiFunction;
      final error = ContractFunctionExecutionError(
        functionName: 'f',
        cause: StateError('x'),
        abi: f,
        args: [
          [BigInt.from(5), '0xabc'],
          [
            [1, true],
            [2, false],
          ],
          BigInt.from(7),
        ],
      );
      // viem: formatAbiItem(..., {includeName: true}) and
      // formatAbiItemWithArgs, the object and array arguments as JSON with
      // bigints as strings.
      expect(
        error.metaMessages.last,
        '  function:  f((uint256 a, address b), (uint8 x, bool y)[], uint256 n)\n'
        '  args:      ${' ' * 1}'
        '({"a":"5","b":"0xabc"}, [{"x":1,"y":true},{"x":2,"y":false}], 7)',
      );
    });

    test('prints a nested tuple and a null argument as viem does', () {
      final f =
          parseAbiItem(
                'function f((uint256 a, (address b, bytes c) inner) p, '
                'uint256[] xs)',
              )
              as AbiFunction;
      final error = ContractFunctionExecutionError(
        functionName: 'f',
        cause: StateError('x'),
        abi: f,
        args: [
          [
            BigInt.from(5),
            [
              '0xabc',
              Uint8List.fromList([0xab, 0xcd]),
            ],
          ],
          null,
        ],
      );
      expect(
        error.metaMessages.last,
        '  function:  f((uint256 a, (address b, bytes c)), uint256[] xs)\n'
        '  args:      ${' ' * 1}'
        '({"a":"5","inner":{"b":"0xabc","c":"0xabcd"}}, null)',
      );
    });

    test('prints a missing argument as undefined and an array as JSON', () {
      final f =
          parseAbiItem('function f(uint256[] xs, bytes b, string s)')
              as AbiFunction;
      final error = ContractFunctionExecutionError(
        functionName: 'f',
        cause: StateError('x'),
        abi: f,
        args: [
          [BigInt.one, BigInt.two],
          Uint8List.fromList([0xab]),
        ],
      );
      expect(
        error.metaMessages.last,
        contains('args:       (["1","2"], 0xab, undefined)'),
      );
    });

    test('prints a custom error with tuple inputs with names', () {
      final tupleError =
          parseAbiItem('error Bad((uint256 a, address b) p)') as AbiError;
      final raw = encodeErrorResult(tupleError, [
        [BigInt.from(3), '0x00000000000000000000000000000000000000aa'],
      ]);
      final error = ContractFunctionRevertedError(
        functionName: 'f',
        errors: [tupleError],
        raw: raw,
      );
      expect(error.metaMessages, [
        'Error: Bad((uint256 a, address b))',
        '       ${' ' * 3}'
            '({"a":"3","b":"0x00000000000000000000000000000000000000AA"})',
      ]);
    });

    test('summarizes a non-ViemError cause generically', () {
      final error = ContractFunctionExecutionError(
        functionName: 'transfer',
        cause: StateError('boom'),
      );
      expect(
        error.shortMessage,
        'An unknown error occurred while executing the contract function '
        '"transfer".',
      );
    });
  });

  group('CallExecutionError', () {
    Chain chainWith(String symbol) => Chain(
      id: 137,
      name: 'Polygon',
      nativeCurrency: NativeCurrency(name: 'POL', symbol: symbol, decimals: 18),
      rpcUrls: const [],
    );
    String valueLine(Chain? chain) => CallExecutionError(
      cause: StateError('x'),
      value: BigInt.from(10).pow(18),
      chain: chain,
    ).metaMessages.last;

    test("shows the chain's native-currency symbol", () {
      expect(valueLine(chainWith('POL')), contains('value:  1 POL'));
    });

    test('falls back to ETH without a chain or with an empty symbol', () {
      expect(valueLine(null), contains('value:  1 ETH'));
      expect(valueLine(chainWith('')), contains('value:  1 ETH'));
    });
  });
}
