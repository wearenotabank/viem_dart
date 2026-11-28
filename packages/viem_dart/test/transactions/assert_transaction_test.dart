import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/accounts.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/viem_dart.dart';

class _NoTransport extends Transport {
  _NoTransport() : super(const TransportConfig());

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) =>
      throw StateError('signing must not reach the node');
}

void main() {
  final account = privateKeyToAccount(hexToBytes(padHex('0x1')));
  const to = '0x70997970c51812dc3a010c7d01b50e0d17dc79c8';
  const badChecksum = '0x5AAeb6053F3E94C9b9A09f33669435E7Ef1BeAed';
  final maxUint256 = (BigInt.one << 256) - BigInt.one;
  final tooHigh = maxUint256 + BigInt.one;
  final hash32 = Uint8List(32)..[0] = 1;

  LegacyTransaction legacy({String? to, BigInt? chainId, BigInt? gasPrice}) =>
      LegacyTransaction(
        nonce: BigInt.zero,
        gasPrice: gasPrice ?? BigInt.one,
        gasLimit: BigInt.from(21000),
        to: to,
        value: BigInt.zero,
        data: Uint8List(0),
        chainId: chainId,
      );
  Eip2930Transaction eip2930({String? to, BigInt? chainId, BigInt? gasPrice}) =>
      Eip2930Transaction(
        chainId: chainId ?? BigInt.one,
        nonce: BigInt.zero,
        gasPrice: gasPrice ?? BigInt.one,
        gasLimit: BigInt.from(21000),
        to: to,
        value: BigInt.zero,
        data: Uint8List(0),
        accessList: const [],
      );
  Eip1559Transaction eip1559({
    String? to,
    BigInt? chainId,
    BigInt? tip,
    BigInt? cap,
  }) => Eip1559Transaction(
    chainId: chainId ?? BigInt.one,
    nonce: BigInt.zero,
    maxPriorityFeePerGas: tip ?? BigInt.one,
    maxFeePerGas: cap ?? BigInt.two,
    gasLimit: BigInt.from(21000),
    to: to,
    value: BigInt.zero,
    data: Uint8List(0),
    accessList: const [],
  );
  Eip4844Transaction eip4844({
    String to = to,
    BigInt? chainId,
    BigInt? tip,
    BigInt? cap,
    List<Uint8List>? hashes,
  }) => Eip4844Transaction(
    chainId: chainId ?? BigInt.one,
    nonce: BigInt.zero,
    maxPriorityFeePerGas: tip ?? BigInt.one,
    maxFeePerGas: cap ?? BigInt.two,
    gasLimit: BigInt.from(21000),
    to: to,
    value: BigInt.zero,
    data: Uint8List(0),
    accessList: const [],
    maxFeePerBlobGas: BigInt.one,
    blobVersionedHashes: hashes ?? [hash32],
  );
  Eip7702Transaction eip7702({
    String? to,
    BigInt? chainId,
    BigInt? tip,
    BigInt? cap,
    String authAddress = to,
    BigInt? authChainId,
  }) => Eip7702Transaction(
    chainId: chainId ?? BigInt.one,
    nonce: BigInt.zero,
    maxPriorityFeePerGas: tip ?? BigInt.one,
    maxFeePerGas: cap ?? BigInt.two,
    gasLimit: BigInt.from(21000),
    to: to,
    value: BigInt.zero,
    data: Uint8List(0),
    accessList: const [],
    authorizationList: [
      Authorization(
        chainId: authChainId ?? BigInt.one,
        address: authAddress,
        nonce: BigInt.zero,
        yParity: 0,
        r: BigInt.one,
        s: BigInt.one,
      ),
    ],
  );

  /// Every way to reach the check of one envelope: the type's serialiser,
  /// its hash, its signer, the envelope dispatcher and `signTransaction`.
  Map<String, void Function()> entries(TransactionEnvelope tx) {
    final client = WalletClient(transport: _NoTransport(), account: account);
    return {
      'serialize': () => switch (tx) {
        LegacyTransaction() => serializeLegacyTransaction(tx),
        Eip2930Transaction() => serializeEip2930Transaction(tx),
        Eip1559Transaction() => serializeEip1559Transaction(tx),
        Eip4844Transaction() => serializeEip4844Transaction(tx),
        Eip7702Transaction() => serializeEip7702Transaction(tx),
      },
      'sign': () => switch (tx) {
        LegacyTransaction() => signLegacyTransaction(tx, account),
        Eip2930Transaction() => signEip2930Transaction(tx, account),
        Eip1559Transaction() => signEip1559Transaction(tx, account),
        Eip4844Transaction() => signEip4844Transaction(tx, account),
        Eip7702Transaction() => signEip7702Transaction(tx, account),
      },
      'signTransaction': () => client.signTransaction(tx),
      'assertTransactionEnvelope': () => assertTransactionEnvelope(tx),
    };
  }

  void rejects(
    String name,
    TransactionEnvelope Function() tx,
    Matcher matcher,
  ) {
    test(name, () {
      for (final entry in entries(tx()).entries) {
        expect(entry.value, throwsA(matcher), reason: entry.key);
      }
    });
  }

  group('invalid to', () {
    for (final (name, make) in <(String, TransactionEnvelope Function(String))>[
      ('legacy', (a) => legacy(to: a)),
      ('EIP-2930', (a) => eip2930(to: a)),
      ('EIP-1559', (a) => eip1559(to: a)),
      ('EIP-4844', (a) => eip4844(to: a)),
      ('EIP-7702', (a) => eip7702(to: a)),
    ]) {
      rejects(
        '$name: wrong checksum',
        () => make(badChecksum),
        isA<InvalidAddressError>().having(
          (e) => e.address,
          'address',
          badChecksum,
        ),
      );
      rejects(
        '$name: two bytes',
        () => make('0x1234'),
        isA<InvalidAddressError>(),
      );
    }
  });

  group('empty to is no to', () {
    test('serialises as the same bytes as a null to', () {
      expect(
        serializeLegacyTransaction(legacy(to: '')),
        serializeLegacyTransaction(legacy()),
      );
      expect(
        serializeEip2930Transaction(eip2930(to: '')),
        serializeEip2930Transaction(eip2930()),
      );
      expect(
        serializeEip1559Transaction(eip1559(to: '')),
        serializeEip1559Transaction(eip1559()),
      );
      expect(
        serializeEip7702Transaction(eip7702(to: '')),
        serializeEip7702Transaction(eip7702()),
      );
    });
    test('EIP-4844 encodes an empty to as no bytes', () {
      expect(
        serializeEip4844Transaction(eip4844(to: '')),
        isNot(serializeEip4844Transaction(eip4844())),
      );
      expect(
        parseEip4844Transaction(
          serializeEip4844Transaction(eip4844(to: '')),
        ).to,
        anyOf(isNull, isEmpty, '0x'),
      );
    });
  });

  group('chain id', () {
    for (final id in [BigInt.zero, BigInt.from(-1)]) {
      final matcher = isA<InvalidChainIdError>().having(
        (e) => e.chainId,
        'chainId',
        id,
      );
      rejects('legacy $id', () => legacy(chainId: id), matcher);
      rejects('EIP-2930 $id', () => eip2930(chainId: id), matcher);
      rejects('EIP-1559 $id', () => eip1559(chainId: id), matcher);
      rejects('EIP-4844 $id', () => eip4844(chainId: id), matcher);
      rejects('EIP-7702 $id', () => eip7702(chainId: id), matcher);
    }
    test('a legacy transaction without a chain id is accepted', () {
      expect(entries(legacy())['sign']!, returnsNormally);
    });
    test('the message is viem\'s', () {
      expect(
        InvalidChainIdError(chainId: BigInt.zero).shortMessage,
        'Chain ID "0" is invalid.',
      );
    });
  });

  group('fee cap above 2^256 - 1', () {
    final matcher = isA<FeeCapTooHighError>().having(
      (e) => e.maxFeePerGas,
      'maxFeePerGas',
      tooHigh,
    );
    rejects('legacy gasPrice', () => legacy(gasPrice: tooHigh), matcher);
    rejects('EIP-2930 gasPrice', () => eip2930(gasPrice: tooHigh), matcher);
    rejects('EIP-1559', () => eip1559(cap: tooHigh), matcher);
    rejects('EIP-4844', () => eip4844(cap: tooHigh), matcher);
    rejects('EIP-7702', () => eip7702(cap: tooHigh), matcher);
    test('2^256 - 1 itself is accepted', () {
      expect(entries(eip1559(cap: maxUint256))['sign']!, returnsNormally);
      expect(entries(legacy(gasPrice: maxUint256))['sign']!, returnsNormally);
    });
    test('the message is viem\'s', () {
      expect(
        FeeCapTooHighError(maxFeePerGas: tooHigh).shortMessage,
        startsWith('The fee cap (`maxFeePerGas` = '),
      );
      expect(
        FeeCapTooHighError(maxFeePerGas: tooHigh).shortMessage,
        endsWith('cannot be higher than the maximum allowed value (2^256-1).'),
      );
    });
  });

  group('tip above the fee cap', () {
    final matcher = isA<TipAboveFeeCapError>();
    rejects(
      'EIP-1559',
      () => eip1559(tip: BigInt.from(3), cap: BigInt.two),
      matcher,
    );
    rejects(
      'EIP-4844',
      () => eip4844(tip: BigInt.from(3), cap: BigInt.two),
      matcher,
    );
    rejects(
      'EIP-7702',
      () => eip7702(tip: BigInt.from(3), cap: BigInt.two),
      matcher,
    );
    test('a tip equal to the cap is accepted', () {
      expect(
        entries(eip7702(tip: BigInt.two, cap: BigInt.two))['sign']!,
        returnsNormally,
      );
    });
  });

  group('EIP-4844 blob versioned hashes', () {
    rejects('none', () => eip4844(hashes: const []), isA<EmptyBlobError>());
    rejects(
      'a hash of 31 bytes',
      () => eip4844(hashes: [Uint8List(31)..[0] = 1]),
      isA<InvalidVersionedHashSizeError>().having((e) => e.size, 'size', 31),
    );
    rejects(
      'a hash of version 0',
      () => eip4844(hashes: [Uint8List(32)]),
      isA<InvalidVersionedHashVersionError>().having(
        (e) => e.version,
        'version',
        0,
      ),
    );
    rejects(
      'a bad hash after a good one',
      () => eip4844(hashes: [hash32, Uint8List(32)..[0] = 2]),
      isA<InvalidVersionedHashVersionError>().having(
        (e) => e.version,
        'version',
        2,
      ),
    );
    rejects(
      'the blobs are checked before the fee fields, as in viem',
      () => eip4844(hashes: const [], tip: BigInt.from(3)),
      isA<EmptyBlobError>(),
    );
    test('messages are viem\'s', () {
      expect(
        const EmptyBlobError().shortMessage,
        'Blob data must not be empty.',
      );
      final size = InvalidVersionedHashSizeError(hash: Uint8List(2), size: 2);
      expect(size.shortMessage, 'Versioned hash "0x0000" size is invalid.');
      expect(size.metaMessages, ['Expected: 32', 'Received: 2']);
      final version = InvalidVersionedHashVersionError(
        hash: Uint8List(1),
        version: 0,
      );
      expect(version.shortMessage, 'Versioned hash "0x00" version is invalid.');
      expect(version.metaMessages, ['Expected: 1', 'Received: 0']);
    });
  });

  group('EIP-7702 authorisation', () {
    rejects(
      'an invalid address',
      () => eip7702(to: to, authAddress: '0x1234'),
      isA<InvalidAddressError>().having((e) => e.address, 'address', '0x1234'),
    );
    rejects(
      'a wrong checksum',
      () => eip7702(authAddress: badChecksum),
      isA<InvalidAddressError>(),
    );
    rejects(
      'a negative chain id',
      () => eip7702(authChainId: BigInt.from(-1)),
      isA<InvalidChainIdError>(),
    );
    test('chain id 0 (any chain) is accepted', () {
      expect(
        entries(eip7702(authChainId: BigInt.zero))['sign']!,
        returnsNormally,
      );
    });
    rejects(
      'the authorisations are checked before the fee fields, as in viem',
      () => eip7702(authAddress: '0x1234', chainId: BigInt.zero),
      isA<InvalidAddressError>(),
    );
  });

  group('a valid envelope', () {
    test('every type signs', () {
      for (final tx in <TransactionEnvelope>[
        legacy(to: to, chainId: BigInt.one),
        eip2930(to: to),
        eip1559(to: to),
        eip4844(),
        eip7702(to: to),
      ]) {
        expect(entries(tx)['signTransaction']!, returnsNormally);
      }
    });
  });
}
