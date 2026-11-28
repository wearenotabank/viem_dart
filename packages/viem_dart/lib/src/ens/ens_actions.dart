import 'dart:typed_data';

import '../abi/abi_item.dart';
import '../abi/function_data.dart';
import '../abi/human_readable/parse_abi.dart';
import '../actions/public/contract_actions.dart'; // for PublicClient.readContract()
import '../client/client.dart';
import '../utils/address.dart';
import '../utils/hex.dart';
import 'avatar_uri.dart';
import 'dns_encode.dart';
import 'namehash.dart';
import 'universal_resolver.dart';

final AbiFunction _addr =
    parseAbiItem('function addr(bytes32 node) returns (address)')
        as AbiFunction;

final AbiFunction _addrWithCoinType =
    parseAbiItem(
          'function addr(bytes32 node, uint256 coinType) returns (bytes)',
        )
        as AbiFunction;

final AbiFunction _text =
    parseAbiItem('function text(bytes32 node, string key) returns (string)')
        as AbiFunction;

final AbiFunction _findResolver =
    parseAbiItem(
          'function findResolver(bytes name) returns (address, bytes32, uint256)',
        )
        as AbiFunction;

/// Core ENS forward/reverse resolution actions, built on
/// [UniversalResolverActions].
extension EnsActions on PublicClient {
  /// Resolves [name]'s address record. Without [coinType], calls the
  /// resolver's `addr(bytes32)` (the ETH mainnet address, per ENSIP-1) and
  /// returns an EIP-55-checksummed address. With [coinType] (a SLIP-44
  /// coin type, per ENSIP-9/11), calls the multicoin `addr(bytes32,
  /// uint256)` instead — returned as a checksummed address when the
  /// result is exactly 20 bytes (i.e. another EVM chain), otherwise as
  /// raw hex (non-EVM coin address formats aren't decoded further).
  ///
  /// Returns `null` if [name] has no address record set — distinguishing
  /// "not set" from a genuine RPC/network error, which still throws.
  ///
  /// The Universal Resolver's `HttpError`, `ResolverError`,
  /// `ResolverNotContract`, `ResolverNotFound`, `ReverseAddressMismatch` and
  /// `UnsupportedResolverProfile` reverts (see
  /// [isNullUniversalResolverError]) return `null`, as in viem. With
  /// [strict] set, they are thrown instead, as the
  /// [ContractFunctionExecutionError] of the read (its `cause` is a
  /// [ContractFunctionRevertedError] whose `data` names the error). Every
  /// other failure is thrown: a failure of the read as a
  /// [ContractFunctionExecutionError], a decoding failure of the resolver's
  /// answer as the decoder threw it, and a chain without a Universal Resolver
  /// as a [StateError]. Difference from viem: it reads the
  /// Universal Resolver through the one-function `readContract` of this
  /// package, and there is no `gatewayUrls`, `universalResolverAddress` or
  /// chain `ensTlds` check (the address comes from the client's chain).
  Future<String?> getEnsAddress({
    required String name,
    BigInt? coinType,
    BigInt? blockNumber,
    String blockTag = 'latest',
    bool strict = false,
  }) async {
    final node = hexToBytes(namehash(name));
    final abi = coinType == null ? _addr : _addrWithCoinType;
    final callData = encodeFunctionData(
      abi,
      coinType == null ? [node] : [node, coinType],
    );

    try {
      final resolved = await universalResolverResolve(
        name: name,
        data: callData,
        blockNumber: blockNumber,
        blockTag: blockTag,
      );
      if (resolved.data.isEmpty) return null;

      final decoded = decodeFunctionResult(abi, resolved.data).single;
      if (coinType == null) {
        final address = decoded as String;
        return hexToBigInt(address) == BigInt.zero ? null : address;
      }

      final raw = decoded as Uint8List;
      if (raw.isEmpty) return null;
      return raw.length == 20 ? getAddress(bytesToHex(raw)) : bytesToHex(raw);
    } on Object catch (error) {
      if (!strict && isNullUniversalResolverError(error)) return null;
      rethrow;
    }
  }

  /// Resolves [address]'s primary ENS name (reverse resolution). Returns
  /// `null` if no primary name is set.
  ///
  /// The Universal Resolver's `HttpError`, `ResolverError`,
  /// `ResolverNotContract`, `ResolverNotFound`, `ReverseAddressMismatch` and
  /// `UnsupportedResolverProfile` reverts (see
  /// [isNullUniversalResolverError]) return `null`, as in viem. With
  /// [strict] set, they are thrown instead, as the
  /// [ContractFunctionExecutionError] of the read (its `cause` is a
  /// [ContractFunctionRevertedError] whose `data` names the error). Every
  /// other failure is thrown: a failure of the read as a
  /// [ContractFunctionExecutionError], a decoding failure of the resolver's
  /// answer as the decoder threw it, and a chain without a Universal Resolver
  /// as a [StateError]. Difference from viem: it reads the
  /// Universal Resolver through the one-function `readContract` of this
  /// package, and there is no `gatewayUrls` or `universalResolverAddress` (the
  /// address comes from the client's chain; viem's `getEnsName` has no
  /// `ensTlds` check either).
  Future<String?> getEnsName({
    required String address,
    BigInt? coinType,
    BigInt? blockNumber,
    String blockTag = 'latest',
    bool strict = false,
  }) async {
    try {
      final reversed = await universalResolverReverse(
        address: address,
        coinType: coinType,
        blockNumber: blockNumber,
        blockTag: blockTag,
      );
      return reversed.name.isEmpty ? null : reversed.name;
    } on Object catch (error) {
      if (!strict && isNullUniversalResolverError(error)) return null;
      rethrow;
    }
  }

  /// Resolves [name]'s `text(bytes32,string)` record for [key] (e.g.
  /// `'com.twitter'`, `'url'`, `'avatar'` — see ENSIP-5 for the common
  /// key registry). Returns `null` if unset.
  ///
  /// The Universal Resolver's `HttpError`, `ResolverError`,
  /// `ResolverNotContract`, `ResolverNotFound`, `ReverseAddressMismatch` and
  /// `UnsupportedResolverProfile` reverts (see
  /// [isNullUniversalResolverError]) return `null`, as in viem. With
  /// [strict] set, they are thrown instead, as the
  /// [ContractFunctionExecutionError] of the read (its `cause` is a
  /// [ContractFunctionRevertedError] whose `data` names the error). Every
  /// other failure is thrown: a failure of the read as a
  /// [ContractFunctionExecutionError], a decoding failure of the resolver's
  /// answer as the decoder threw it, and a chain without a Universal Resolver
  /// as a [StateError]. Difference from viem: it reads the
  /// Universal Resolver through the one-function `readContract` of this
  /// package, and there is no `gatewayUrls`, `universalResolverAddress` or
  /// chain `ensTlds` check (the address comes from the client's chain).
  Future<String?> getEnsText({
    required String name,
    required String key,
    BigInt? blockNumber,
    String blockTag = 'latest',
    bool strict = false,
  }) async {
    final node = hexToBytes(namehash(name));
    final callData = encodeFunctionData(_text, [node, key]);

    try {
      final resolved = await universalResolverResolve(
        name: name,
        data: callData,
        blockNumber: blockNumber,
        blockTag: blockTag,
      );
      if (resolved.data.isEmpty) return null;

      final decoded =
          decodeFunctionResult(_text, resolved.data).single as String;
      return decoded.isEmpty ? null : decoded;
    } on Object catch (error) {
      if (!strict && isNullUniversalResolverError(error)) return null;
      rethrow;
    }
  }

  /// Resolves [name]'s `avatar` text record to a directly usable URI (an
  /// IPFS/Arweave record becomes a gateway URL, `http(s)://` passes
  /// through, inline content becomes a `data:` URI) — see
  /// [resolveAvatarUri]. Returns `null` if no avatar is set, and, unless
  /// [strict] is set, for the Universal Resolver errors [getEnsText]
  /// returns `null` for. Difference from viem: no `gatewayUrls`,
  /// `assetGatewayUrls` or `universalResolverAddress`; viem returns `null`
  /// when the avatar record cannot be parsed, here an `eip155:` record throws.
  ///
  /// Throws [UnsupportedError] for an NFT avatar record (`eip155:...`),
  /// which needs an additional onchain call plus fetching the token's
  /// metadata — not yet supported (call [getEnsText] with key `'avatar'`
  /// directly and handle that case yourself if you need it).
  Future<String?> getEnsAvatar({
    required String name,
    String ipfsGateway = 'https://ipfs.io',
    String arweaveGateway = 'https://arweave.net',
    BigInt? blockNumber,
    String blockTag = 'latest',
    bool strict = false,
  }) async {
    final record = await getEnsText(
      name: name,
      key: 'avatar',
      blockNumber: blockNumber,
      blockTag: blockTag,
      strict: strict,
    );
    if (record == null) return null;
    if (record.startsWith('eip155:')) {
      throw UnsupportedError(
        'NFT avatar records (eip155:...) require an additional onchain '
        'tokenURI/uri call plus fetching and parsing the token\'s metadata '
        '— not yet supported. Got: $record',
      );
    }
    return resolveAvatarUri(
      record,
      ipfsGateway: ipfsGateway,
      arweaveGateway: arweaveGateway,
    ).uri;
  }

  /// The resolver contract address registered for [name], via the
  /// Universal Resolver's `findResolver(bytes)` — a dedicated lookup that
  /// doesn't make any resolver-specific record call. Returns the first
  /// output of `findResolver` as the node answered; there is no null
  /// handling and no `strict`, as in viem, whose `getEnsResolver` has none
  /// either and documents no throw for an unregistered name. This library
  /// adds no check of its own: whether the contract reverts or answers the
  /// zero address for an unregistered name is not tested here (no test
  /// reaches a node with the Universal Resolver). A failed read, a revert
  /// included, throws a [ContractFunctionExecutionError]; the read has no
  /// `errors`, as in viem, so a revert has no decoded `data`, only a
  /// `signature`. Difference from viem: no `universalResolverAddress` and no
  /// `ensTlds` check (viem throws for a name outside the chain's `ensTlds`).
  Future<String> getEnsResolver({
    required String name,
    BigInt? blockNumber,
    String blockTag = 'latest',
  }) async {
    final decoded =
        await readContract(
              address: ensUniversalResolverAddress,
              abi: _findResolver,
              args: [dnsEncodeName(name)],
              blockNumber: blockNumber,
              blockTag: blockTag,
            )
            as List<Object?>;
    return decoded[0] as String;
  }
}
