import 'dart:typed_data';

import '../abi/abi_item.dart';
import '../abi/human_readable/parse_abi.dart';
import '../client/client.dart';
import '../utils/hex.dart';
import '../actions/public/contract_actions.dart'; // for PublicClient.readContract()
import '../errors/base_error.dart';
import '../errors/contract_error.dart';
import 'dns_encode.dart';

/// The errors the Universal Resolver reverts with (viem's
/// `universalResolverErrors`), passed to `readContract` so a revert is
/// decoded into [ContractFunctionRevertedError.data]. Not modifiable, as it
/// is shared by every ENS read. Not part of viem's public API (there it is
/// module-private).
final List<AbiError> universalResolverErrors = List.unmodifiable([
  for (final signature in const [
    'error DNSDecodingFailed(bytes dns)',
    'error DNSEncodingFailed(string ens)',
    'error EmptyAddress()',
    'error HttpError(uint16 status, string message)',
    'error InvalidBatchGatewayResponse()',
    'error ResolverError(bytes errorData)',
    'error ResolverNotContract(bytes name, address resolver)',
    'error ResolverNotFound(bytes name)',
    'error ReverseAddressMismatch(string primary, bytes primaryAddress)',
    'error UnsupportedResolverProfile(bytes4 selector)',
  ])
    parseAbiItem(signature) as AbiError,
]);

const _nullUniversalResolverErrors = {
  'HttpError',
  'ResolverError',
  'ResolverNotContract',
  'ResolverNotFound',
  'ReverseAddressMismatch',
  'UnsupportedResolverProfile',
};

/// Whether [error] is one of the Universal Resolver's errors that mean "no
/// result" rather than a failure (viem's `isNullUniversalResolverError`): a
/// [ViemError] with a [ContractFunctionRevertedError] in its cause chain
/// whose decoded error is `HttpError`, `ResolverError`,
/// `ResolverNotContract`, `ResolverNotFound`, `ReverseAddressMismatch` or
/// `UnsupportedResolverProfile`. The ENS actions return `null` for these
/// unless called with `strict: true`. Not part of viem's public API.
bool isNullUniversalResolverError(Object? error) {
  if (error is! ViemError) return false;
  final cause = error.walk((e) => e is ContractFunctionRevertedError);
  if (cause is! ContractFunctionRevertedError) return false;
  return _nullUniversalResolverErrors.contains(cause.data?.errorName);
}

final AbiFunction _resolveWithGateways =
    parseAbiItem(
          'function resolveWithGateways(bytes name, bytes data, string[] gateways) '
          'view returns (bytes, address)',
        )
        as AbiFunction;

final AbiFunction _reverseWithGateways =
    parseAbiItem(
          'function reverseWithGateways(bytes reverseName, uint256 coinType, string[] gateways) '
          'view returns (string resolvedName, address resolver, address reverseResolver)',
        )
        as AbiFunction;

/// Actions for calling ENS's Universal Resolver directly — the shared
/// plumbing `getEnsAddress`/`getEnsName`/`getEnsText`/`getEnsAvatar`/
/// `getEnsResolver` build on. Most callers should prefer those instead of
/// calling [universalResolverResolve]/[universalResolverReverse] directly.
///
/// **Known gap**: offchain (CCIP-Read, ENSIP-10 wildcard) resolution isn't
/// supported — [gateways] defaults to empty, so a name whose resolver
/// requires an offchain lookup will surface as a [ContractFunctionExecutionError]
/// (an undecoded `OffchainLookup` revert, as that error is not in
/// [universalResolverErrors]), also when `strict` is false, and not resolve.
/// viem passes a local batch gateway and follows the lookup. Everyday onchain-resolvable names (the overwhelming
/// majority of registered `.eth` names) are unaffected.
extension UniversalResolverActions on PublicClient {
  /// The connected chain's `ensUniversalResolver` contract address —
  /// throws a [StateError] if the client has no [PublicClient.chain] set,
  /// or the chain has no Universal Resolver registered (ENS is a
  /// mainnet-anchored system; most chains don't have one).
  String get ensUniversalResolverAddress {
    final currentChain = chain;
    if (currentChain == null) {
      throw StateError('ENS actions require a Client created with a chain.');
    }
    final contract = currentChain.contracts?['ensUniversalResolver'];
    if (contract == null) {
      throw StateError(
        'Chain "${currentChain.name}" has no ensUniversalResolver contract '
        'registered — ENS resolution is only available on chains where '
        'it is (currently: mainnet, sepolia).',
      );
    }
    return contract.address;
  }

  /// Resolves [name] (DNS-encoded internally — see [dnsEncodeName]) via
  /// the Universal Resolver's `resolveWithGateways(name, data, gateways)`:
  /// [data] is the ABI-encoded call to make against [name]'s resolver
  /// (e.g. `addr(bytes32)`, `text(bytes32,string)`) — the Universal
  /// Resolver finds the right resolver contract and forwards the call.
  ///
  /// Returns the target resolver call's own raw ABI-encoded return bytes
  /// (decode with the same ABI you encoded [data] with) and the resolver
  /// contract's address.
  Future<({Uint8List data, String resolver})> universalResolverResolve({
    required String name,
    required Uint8List data,
    List<String> gateways = const [],
    BigInt? blockNumber,
    String blockTag = 'latest',
  }) async {
    final decoded =
        await readContract(
              address: ensUniversalResolverAddress,
              abi: _resolveWithGateways,
              args: [dnsEncodeName(name), data, gateways],
              errors: universalResolverErrors,
              blockNumber: blockNumber,
              blockTag: blockTag,
            )
            as List<Object?>;
    return (data: decoded[0] as Uint8List, resolver: decoded[1] as String);
  }

  /// Reverse-resolves [address] (its primary ENS name) via the Universal
  /// Resolver's `reverseWithGateways(address, coinType, gateways)`.
  /// [coinType] defaults to `60` (ETH mainnet, per SLIP-44/ENSIP-9/11) —
  /// pass a chain-specific value (`0x80000000 | chainId`, per ENSIP-11)
  /// for an L2's own reverse records, where supported.
  Future<({String name, String resolver, String reverseResolver})>
  universalResolverReverse({
    required String address,
    BigInt? coinType,
    List<String> gateways = const [],
    BigInt? blockNumber,
    String blockTag = 'latest',
  }) async {
    final decoded =
        await readContract(
              address: ensUniversalResolverAddress,
              abi: _reverseWithGateways,
              args: [
                hexToBytes(address),
                coinType ?? BigInt.from(60),
                gateways,
              ],
              errors: universalResolverErrors,
              blockNumber: blockNumber,
              blockTag: blockTag,
            )
            as List<Object?>;
    return (
      name: decoded[0] as String,
      resolver: decoded[1] as String,
      reverseResolver: decoded[2] as String,
    );
  }
}
