# Changelog

## Unreleased

## 0.2.0

### Breaking: errors that actions throw

A failing call, write, multicall or ENS read now throws viem's wrapper errors, and bad input throws the typed error viem throws. A `catch` or `on` clause for `RpcError`, `RangeError` or `FormatException` around these calls may no longer match; walk the cause chain with `ViemError.walk` instead.

- **Breaking:** the contract-call and revert error messages match viem's formats (issue #24). The `Contract Call:` block and the `Error:` line print a tuple input with the names of its components (`f((uint256 a, address b))`, was `f((uint256,address) p)`), and the arguments as viem's `formatAbiItemWithArgs` does: one entry per input, a list or tuple as JSON with integers above 48 bits as strings (smaller ones as numbers), `undefined` for a missing argument. `CallExecutionError` shows `value` in the native-currency symbol of the client's chain (`ETH` without a chain), takes a new optional `chain`, and `call` and the auto-batched read pass `PublicClient.chain`. When revert data matches an error of the ABI but its arguments fail to decode, the decoding error is now the `cause` of the `ContractFunctionRevertedError`, as in viem.
  **What a caller must change:** code that read the error chain below such a revert with `walk` finds `null` in that one case for `RpcError`, `ExecutionRevertedError` and `CallExecutionError` (with its `Raw Call Arguments:`), and for `TransactionExecutionError` on the `writeContract` path; read `cause` (the decoding error) instead, or `raw` for the revert data. Code that matched the old text of the `Contract Call:` or `value: … ETH` lines must match the new one. Differences from viem are in `docs/viem-mapping.md`.

- **Breaking:** a failing contract call is wrapped as viem wraps it (issue #1, point 1). `call` throws `CallExecutionError` (the call's arguments, and as `cause` an `ExecutionRevertedError` when the node reports a revert, else the original error). `readContract`, `simulateContract`, the generated typed reads (`<Name>Contract`) and `Contract.read` / `Contract.simulate` throw `ContractFunctionExecutionError` (function name, address, arguments, function, sender) whose `cause` is a `ContractFunctionRevertedError` for a revert (viem's condition, `RpcError.isExecutionReverted`), a `ContractFunctionZeroDataError` for `0x` from a function with outputs, or the original error. The revert error carries `raw` (the revert data), `reason` (`Error(string)` text, `Panic` description, or the node's message when it sent no data), `data` (the decoded error) and `signature` (the selector when no error of the ABI matched). Custom errors are decoded against the new `errors:` parameter of `readContract` / `simulateContract` (`Contract` and the generated reads pass the `error` items of their ABI); `decodeRevertData`, `solidityError`, `solidityPanic` and `panicReasons` are new in `abi.dart`, `ViemError.walk` follows the cause chain.
  **What a caller must change:**
  - `call` now throws `CallExecutionError` where it threw `RpcError` (a `catch (RpcError)` or `on RpcError` no longer matches); the ENS actions throw a `ContractFunctionExecutionError`, see issue #23 below. Read the node's error with `error.walk((e) => e is RpcError)`; `code`, `data`, `revertData`, `details` and `isExecutionReverted` stay on it. A revert is `CallExecutionError` → `ExecutionRevertedError` → `RpcError`.
  - `readContract`, `simulateContract`, `Contract.read`, `Contract.simulate` and the generated reads throw `ContractFunctionExecutionError` where they threw `RpcError`, and a bare `RangeError` for `0x` from a function with outputs (now a `ContractFunctionZeroDataError` cause). A revert is its `cause`, a `ContractFunctionRevertedError`; walk to the `RpcError` as above.
  - A batched `readContract` (`multicallBatch`) used to throw the `ContractFunctionRevertedError` itself. It now throws a `ContractFunctionExecutionError` with the `ContractFunctionRevertedError` as `cause` (read `(error as ContractFunctionExecutionError).cause`). A sub-call that returns `0x` or undecodable data fails only its own read; the others of the batch resolve. When the request itself fails, every read of the batch fails with a `ContractFunctionExecutionError` whose `cause` is a `CallExecutionError` for the Multicall3 address, as viem has it (for a `0x` answer its `cause` is an `AbiDecodingZeroDataError`, not a zero-data error of the read's function; was a `RangeError`); the same holds when Multicall3 returns another number of results than reads. The `CallExecutionError` carries only the Multicall3 address, not viem's call data.
  - `ContractFunctionRevertedError.data` changed type from `Uint8List?` to `DecodedRevert?` (new, in `abi.dart`: `abiItem`, `errorName`, `args`). The raw bytes are now `error.raw`; `reason` is also set for `Panic` and, when the node sent no data, is the node's message; `signature` is the selector of data that matched no error. The constructor takes `errors`, `raw` and `message` instead of `reason` and `data` and is now a factory, so a subclass can no longer extend it. `ContractFunctionZeroDataError` and `ContractFunctionExecutionError` gained fields (`cause` on the first; `abi` and `sender` on the second), and the second's message and meta lines changed shape (the `Contract Call:` block follows viem's).
  - `verifyHash`: on the ERC-1271 path a non-revert node error of the `eth_call` is rethrown as `CallExecutionError` (was `RpcError`); on the ERC-6492 (deployless) path it is still a bare `RpcError`. A revert still gives `false` on both.
  - New in `abi.dart`: `DecodedRevert`, `decodeRevertData`, `solidityError`, `solidityPanic`, `panicReasons`; in `viem_dart.dart`: `CallExecutionError`, `ExecutionRevertedError`, `ViemError.walk`; in both: `AbiErrorSignatureNotFoundError` (its `cause` is the call's error); and and the `errors:` parameter of `readContract` / `simulateContract`.
  - Not wrapped as contract-function errors: `verifyHash`. Differences from viem are in `docs/viem-mapping.md`.

- **Breaking:** a failing `writeContract` is wrapped as viem wraps it (issue #22). `sendTransaction` throws `TransactionExecutionError` and `estimateGas` throws `EstimateGasExecutionError` (the request's arguments, and as `cause` an `ExecutionRevertedError` when the node reports a revert, else the original error); `writeContract` and `Contract.write` / the generated writes throw a `ContractFunctionExecutionError` whose `cause` is a `ContractFunctionRevertedError` for a revert (decoded against the new `errors:` parameter of `writeContract`, which `Contract.write` and the generated `<Name>WalletContract` writes fill from the `error` items of the ABI) with the `TransactionExecutionError` below it, or that `TransactionExecutionError` for any other failure. A generated `<Name>WalletContract` has to be regenerated (`melos run build_runner`) to decode custom errors.
  **What a caller must change:**
  - `sendTransaction`, `writeContract`, `deployContract` and `Contract.write` threw the node's `RpcError` (or the error of the preparation, such as `TipAboveFeeCapError`, `StateError`); a `catch (RpcError)` or `on TipAboveFeeCapError` no longer matches. Read the original with `error.walk((e) => e is RpcError)` or `error.walk((e) => e is TipAboveFeeCapError)`.
  - `estimateGas` threw `RpcError`; it throws `EstimateGasExecutionError` (same `walk`). So does `prepareTransactionRequest`, which calls it, and `sendTransaction`, with it below its own `TransactionExecutionError`.
  - `writeContract` and `Contract.write` throw `ContractFunctionExecutionError`; a revert is its `cause`, a `ContractFunctionRevertedError` (`reason`, `data`, `raw`, `signature`).
  - An invalid address is still thrown first, unwrapped (`InvalidAddressError`); viem wraps it. Of viem's node errors only `ExecutionRevertedError` exists here; a nonce, fee or funds failure is the `RpcError` below the `TransactionExecutionError`.
  - New in `viem_dart.dart`: `TransactionExecutionError`, `EstimateGasExecutionError`, and the `errors:` parameter of `writeContract`. The blank line between the cause's meta lines and the argument block (`Request Arguments:`, `Estimate Gas Arguments:`, `Raw Call Arguments:`, `Contract Call:`) is now left out when the cause has no meta lines, as in viem. The message shows the wallet client's chain and its currency symbol; viem shows them only for a chain passed to the call. `call` uses the shared revert detection too (found in the cause chain). `sendTransaction`, `estimateGas` and `writeContract` keep the stack trace of the error they wrap. Differences from viem are in `docs/viem-mapping.md`.

- **Breaking:** `multicall` reports each failed call as viem does and applies `allowFailure` itself (issue #21). Every call is sent to Multicall3 with `allowFailure: true`, so a failed sub-call no longer reverts the whole request with "Multicall3: call failed". A failed call has `success: false` and an `error`, a `ContractFunctionExecutionError` (function, address, arguments) whose `cause` is a `ContractFunctionRevertedError` (decoded `Error`, `Panic` and the call's `errors`), a `ContractFunctionZeroDataError` (no data from a function with outputs, also for a call that could not be encoded, as viem reports it) or the decoding error. A failed request (the node errors or answers `0x`) is a `ContractFunctionExecutionError` for `aggregate3` on the Multicall3 address, with the `CallExecutionError` (or a zero-data error, was a `RangeError`) as `cause`; with `allowFailure: true` every call carries it as its `error`.
  **What a caller must change:**
  - `MulticallCall` is a class (`MulticallCall(address:, abi:, args:, errors:)`), not a record, and has no `allowFailure`. Pass `allowFailure:` (default `true`, as viem) to `multicall` instead; it applies to all calls.
  - `MulticallResult` is `({bool success, Object? result, Object? error})`: `returnData` is gone (read the revert from `error`), `error` is new.
  - `allowFailure: false` now throws the first failed call's `ContractFunctionExecutionError` (was: the whole request reverted and `CallExecutionError` was thrown around the node's error, without the sub-call's revert data); a request failure is thrown as `ContractFunctionExecutionError` for `aggregate3` (was `CallExecutionError`). With the default `allowFailure: true` a request failure is no longer thrown but returned as each result's `error`.
  - Multicall3 answering with another number of results than calls throws a `ViemError` 'multicall results mismatch' (was a `RangeError`, or surplus results dropped), also with `allowFailure: true`, as viem.
  - `MulticallCall` compares by identity (a record compared by value).
  - Not ported: viem's `batchSize`, `deployless`, `account`, `stateOverride`; results of `allowFailure: false` stay records instead of bare values. Details in `docs/viem-mapping.md`.

- `RpcError` keeps the node's own message in `details` (typed subclasses such as `InternalRpcError` show a fixed short message), prints it as a `Details:` line, and has `isExecutionReverted` (viem's condition: code `3` or `-32603`; `-32000` with exactly `execution reverted` and data) and `revertData` (reads `data.data` when `data` is an object). **Breaking:** `isExecutionReverted` is true for every `-32603`, and `verifyHash` returns `false` for any `-32603` (it rethrew it unless the message said `execution reverted`).

- **Breaking:** new `InvalidAddressError`. ABI parameter encoding (`encodeAbiParameters`, `encodeFunctionData`, and EIP-712 values in `hashTypedData`) throws it, instead of `FormatException`, for an invalid address and also for a mixed-case address with a wrong checksum or an all-uppercase address (as in viem, only all-lowercase or a correct checksum passes; a caller that stores addresses in upper case must lowercase or checksum them first). `call`, `estimateGas`, `readContract`, `simulateContract`, `sendTransaction`, `writeContract` and `prepareTransactionRequest` throw it for a `to` or sender that is not an address or has a wrong checksum, before any request. `getAddress`, `isAddressEqual`, SIWE validation and the `verifyHash` address stay shape-only, as in viem.

- **Breaking:** the ENS actions return `null` for the Universal Resolver's errors, as viem does, and read through `readContract` (issue #23). `getEnsAddress`, `getEnsName`, `getEnsText` and `getEnsAvatar` return `null` when the Universal Resolver reverts with `HttpError`, `ResolverError`, `ResolverNotContract`, `ResolverNotFound`, `ReverseAddressMismatch` or `UnsupportedResolverProfile` (`isNullUniversalResolverError` and `universalResolverErrors` are new exports; viem does not export either), and take `strict` (default `false`) to throw them instead. Any other failure is thrown.
  **What a caller must change:**
  - Code that caught an error to detect "no resolver" or "no primary name" now gets `null`; pass `strict: true` to keep the throw.
  - `getEnsResolver`, `universalResolverResolve`, `universalResolverReverse` and the thrown errors of the four actions above are now a `ContractFunctionExecutionError` (was `RpcError` in 0.1.0); a revert is its `cause`, a `ContractFunctionRevertedError` whose `data.errorName` names the Universal Resolver's error (`universalResolverErrors` lists them). Walk to the `RpcError` with `error.walk((e) => e is RpcError)`. A `0x` answer is a `ContractFunctionZeroDataError` cause. Other failures are thrown: a failure of the read as that error, a decoding failure of the resolver's answer as the decoder threw it (a `RangeError`), a chain without a Universal Resolver as a `StateError`.
  - `getEnsResolver` returns the first output of `findResolver` as the node answered, as viem (no null handling, no `strict`); it makes no claim about an unregistered name. Its revert is not decoded (viem passes no errors for `findResolver`).
  - ENS reads on a client with `multicallBatch` now go through Multicall3 (`readContract` batches; before, each read was its own `eth_call` to the Universal Resolver), as in viem. A failed sub-call gives `null` or, with `strict`, its decoded error; when the whole batch fails, the `cause` is a `CallExecutionError` for the Multicall3 address.
  - An offchain (CCIP-Read) name is thrown as a `ContractFunctionExecutionError` (an undecoded `OffchainLookup` revert), also without `strict`.
  - Not ported: `gatewayUrls`, `universalResolverAddress` and the chain's `ensTlds` check. Details in `docs/viem-mapping.md`.

- **Breaking:** the ABI decoder checks bounds before it allocates, as viem does (issue #19). `decodeAbiParameters` reads every offset, length and value with a bounds check and builds arrays element by element, so 68 bytes of `g(uint256[])` calldata that declare 200 000 000 elements fail at once (they took about 1.8 GB and 4.5 s, and a declared length of `0x7f..7f` ended in `OutOfMemoryError`). It throws only `ViemError`s: the new `PositionOutOfBoundsError` (viem's message, `Position \`p\` is out of bounds (\`0 < position < n\`).`) for a read past the end of the data, `AbiDecodingZeroDataError` for empty data and `AbiDecodingDataSizeTooSmallError` for fewer than 32 bytes (both were thrown only by `decodeFunctionData`), the new `AbiDecodingSizeLimitExceededError` when decoded `bytes` and `string` values exceed 32 times the input (offsets that share one tail), and the new `RecursiveReadLimitExceededError` once more than 8192 reads start at a position an earlier read of the decode started at (offsets that share or point back into one tail, such as a `uint256[][][]` of 19 KB, which took 52 s and 832 MB; a huge `uint256[0][]`). Data of 1 to 31 bytes is now `AbiDecodingDataSizeTooSmallError` also for an empty parameter list (`decodeFunctionResult` of a function without outputs), where it returned `[]`. A read that starts past the end of the data (the first element of an array that begins at the end, a zero-width element there) reports its start as the position, as viem does.
  **What a caller must change:**
  - `decodeAbiParameters`, `decodeFunctionResult`, `decodeErrorResult`, `decodeRevertData` and `decodeFunctionData` no longer throw `RangeError` for short or truncated data; catch `PositionOutOfBoundsError`, `AbiDecodingZeroDataError` and `AbiDecodingDataSizeTooSmallError` (or `ViemError`) instead. `decodeFunctionResult` and `decodeAbiParameters` throw `AbiDecodingZeroDataError` for empty data where they threw `RangeError`.
  - A `string` that is not valid UTF-8 decodes with U+FFFD for each malformed sequence and no longer throws `FormatException` (viem's `TextDecoder` does the same, and a leading byte order mark stays in the string). `decodeEventLog` with `strict: false` therefore now keeps such a `string` argument, and `getContractEvents` with `strict: true` no longer skips such a log.
  - `decodeEventLog` throws `AbiEventSignatureNotFoundError` (new) where it threw `FormatException` for a first topic that is not the event's signature hash, and a `ViemError` where it threw `FormatException` for an indexed topic that is not valid hex. `decodeAbiParameters` still throws `FormatException` for an unsupported ABI type (viem: `InvalidAbiDecodingTypeError`). Strict `decodeEventLog` throws `DecodeLogDataMismatchError` for data that ends before a value it declares (0.1.0 threw a Dart `RangeError` there; a declared length past the end is now covered too).
  - New in `viem_dart.dart` and `abi.dart`: `PositionOutOfBoundsError`, `RecursiveReadLimitExceededError`, `AbiDecodingSizeLimitExceededError`, `AbiEventSignatureNotFoundError`.

### Breaking: changed results, defaults and types

- `Block` fields a node may omit are nullable (`difficulty`, `size`, `gasLimit`, `gasUsed`, `timestamp`, `parentHash`, `sha3Uncles`, `transactionsRoot`, `stateRoot`, `receiptsRoot`, `miner`, `extraData`); `transactions` and `uncles` default to empty. **Breaking** for code that reads them as non-null.

- `PublicClient`, `WalletClient` and `TestClient` take `cacheTime`; `getBlockNumber` reads it unless called with its own `cacheTime`. The default follows viem, `min(pollingInterval, blockTime / 2)` from the chain's block time, and stays 4 s without one. **Breaking:** `getBlockNumber` was uncached before, and now reuses its answer for that time (use `cacheTime: Duration.zero` for a fresh read); on chains with a short block time the window is short (Base 100 ms).

- `isAddress` takes `strict` (default `true`, was shape-only): **breaking** for a mixed-case address with a wrong checksum and for an all-uppercase address, now `false`.

- `estimateGas` takes `stateOverride`; `estimateFeesPerGas` scales the base fee by `baseFeeMultiplier` (default **1.2**, was 2; the chain's `Chain.baseFeeMultiplier` where viem sets one, for example HyperEVM: 2) and takes the caller's `maxPriorityFeePerGas` as the tip. **Visible:** `sendTransaction` and `writeContract` now fill a fee cap of base fee x 1.2 plus the tip (was x 2), so a transaction tolerates less base-fee growth before it waits; a caller-supplied tip goes into the filled cap.

- **Breaking:** `getContractEvents`, `watchContractEvent`, `Contract.getEvents`, `Contract.watchEvent` and the generated event methods no longer throw on a malformed log with the default `strict: false` (issue #17), and a watch stream no longer emits the error and closes. As viem's `parseEventLogs` does, a log with another `topics[0]` (or none) is skipped, a log that cannot be decoded at all (a topic shorter than 32 bytes) is kept with an empty arguments map, and `data` that is not hex is treated as data that cannot be decoded (the topic arguments stay, the rest is left out). `strict: true` skips all of them as before, except one log it now keeps: `data` that is not hex, with every topic present and an event that has no data parameters (nothing is left to decode). An anonymous event takes only a log with as many topics as it has indexed parameters. With an `args` filter, a log kept without a filtered argument is skipped, as viem's `includesArgs` does. Over a `WebSocketTransport` viem decodes differently (strictly, and emits a log that does not fit with empty `args`); here both transports follow the rule above.
  **What a caller must change:** a `catch` around these calls for `RangeError` or `FormatException` from such logs no longer fires; an event now arrives (with `{}` or fewer arguments) where the call threw, and code that reads a field must handle its absence. **With `strict: false`, some logs that used to arrive are now skipped:** a log without topics, and for an anonymous event a log with another topic count or one that does not decode strictly (for example empty data); they came back partly decoded before. The generated methods skip a log whose arguments did not all decode, as before.

- **Breaking:** the transaction serialisers run viem's local checks (issue #18). Every `serialize*Transaction` (so `hash*Transaction`, `sign*Transaction` and `WalletClient.signTransaction`) throws before it encodes what viem's `assertTransaction*` reject: `InvalidAddressError` for an invalid `to` (checksum checked) or an invalid EIP-7702 authorisation address, `InvalidChainIdError` for a chain id of 0 or below (an authorisation's: below 0), `FeeCapTooHighError` for a fee cap or `gasPrice` above 2^256 - 1, `TipAboveFeeCapError` for a tip above the cap (EIP-1559, EIP-4844, EIP-7702), and for EIP-4844 `EmptyBlobError`, `InvalidVersionedHashSizeError` and `InvalidVersionedHashVersionError`. All of these were signed before. The new errors and the `assertTransaction*` functions are exported. An empty `to` (`''`) is no `to` in every serialiser, as viem encodes it, so `sendTransaction(to: '')` no longer fails with a `FormatException`; `estimateGas` and `sendTransaction` leave an empty `to` out of the `eth_estimateGas` request, as viem does (`call` still sends `to: ''`, as viem).
  **What a caller must change:** envelopes built by hand must pass the checks above, and a `catch` around `signTransaction` or a `serialize*` / `sign*` / `hash*Transaction` call can now see these errors. `sendTransaction` already threw `InvalidAddressError` and `TipAboveFeeCapError`; it does so unchanged. Not ported: the check that the node's chain matches the envelope's, and the check that a legacy or EIP-2930 transaction has no `maxFeePerGas` / `maxPriorityFeePerGas` (the types have no such fields). Details in `docs/viem-mapping.md`.


- **Breaking:** `decodeEventLog` takes `strict` and it defaults to `true`, as in viem (issue #1). In 0.1.0 a log with fewer topics than the event has indexed parameters was decoded anyway (the indexed parameter without a topic was skipped and the data still decoded), and data that was too short threw a Dart `RangeError`. Now `decodeEventLog` throws `DecodeLogTopicsMismatchError` for the missing topic and `DecodeLogDataMismatchError` for data that is missing or too short. `strict: false` keeps such a log but does **not** restore the 0.1.0 result: an indexed parameter without a topic is read from the data (ahead of the non-indexed ones), so a log that does not fit that layout gives an empty map, without the arguments that did decode in 0.1.0.
  **What a caller must change:** catch `DecodeLogTopicsMismatchError` / `DecodeLogDataMismatchError` (both are a `ViemError`) around a direct `decodeEventLog` call, or pass `strict: false` and check that every argument the code reads is present in the returned map. `getContractEvents`, `watchContractEvent`, `Contract.getEvents`, `Contract.watchEvent` and the generated `get<Name>Events` / `watch<Name>Event` take `strict` with default `false`, as viem: a log that does not fit is kept (decoded as far as it goes), with `strict: true` it is skipped; neither fails the call or closes the stream.

- **Breaking:** `Block.excessBlobGasUsed` is renamed `Block.excessBlobGas` and is read from the JSON key `excessBlobGas`, the key nodes send and viem's `formatBlock` reads (issue #14). The old field read `excessBlobGasUsed`, which no node sends, so it was always `null`. `Block.blobGasUsed` was already read from `blobGasUsed`. **What a caller must change:** replace `block.excessBlobGasUsed` with `block.excessBlobGas`, and a `Block(excessBlobGasUsed: ...)` constructor or `copyWith(excessBlobGasUsed: ...)` argument with `excessBlobGas:`; `toJson` writes, and `fromJson` reads, only `excessBlobGas`.

- **Breaking:** regenerate every `@GenerateAbi` output (`melos run build_runner`) after upgrading, for reads and events as well as writes. The generator changed: the generated read methods pass `errors:` to `readContract` so that custom errors decode (reads generated by 0.1.0 do not decode them), the `get<Name>Events` / `watch<Name>Event` methods take `strict` and skip a log whose arguments did not all decode, and `watch<Name>Event` is no longer an `async*` body (issues #1, #16, #17). Code generated by 0.1.0 casts every argument unconditionally (`m['value'] as BigInt`), so under the new runtime default (`strict: false`, a partial log is kept) it fails with a `TypeError` instead of skipping the log. Only users of the unpublished `viem_dart_builders` (a git or path dependency) are affected.

### Other changes and additions

- New `TipAboveFeeCapError`: a request whose `maxPriorityFeePerGas` exceeds its `maxFeePerGas` is rejected before signing.

- New `decodeFunctionData`; it throws `AbiDecodingZeroDataError` / `AbiDecodingDataSizeTooSmallError` for calldata cut short after the selector.

- `encodeEventTopics` accepts hex text for `bytesN` and `bytes` arguments and rejects non-hex text for `bytesN`.

- `Chain` has optional `blockTime` and `baseFeeMultiplier`, filled from viem's definitions by `tool/chain_extras.dart`, including the values a chain takes from a shared `chainConfig` (OP Stack 2 s; zkSync, Celo and Tempo 1 s).

- `getBlock` and `watchBlocks` with `includeTransactions: true` no longer fail with a `TypeError` on the node's full transaction objects (issue #15). `Block.fromJson` accepts hashes, full objects or a mix, as viem's `formatBlock` does. `Block.transactions` stays the list of hashes; the new `Block.transactionObjects` (`List<Transaction>`, empty for a hash-only block) holds the objects, and `Block.toJson` writes it as a new `transactionObjects` key. `Transaction` gained `maxFeePerBlobGas`, `blobVersionedHashes`, `authorizationList` and `yParity` (EIP-4844 / EIP-7702, as viem's `formatTransaction`; `typeHex` and `blockTimestamp` are left out). A malformed transaction object still fails the block parse, unlike viem's formatter. Difference from viem, where `transactions` itself holds the objects. Not breaking: a caller that read `transactions` as hashes keeps working; `Block`'s constructor gained an optional field.

- Cancelling a polling watch stream (`watchBlockNumber`, `watchBlocks`, `watchPendingTransactions`, `watchEvent`, `watchContractEvent`, `Contract.watchEvent`, and the generated `watch<Name>Event` methods, which no longer wrap the stream in an `async*` body) takes effect at once, as viem's `unwatch` does (issue #16); it used to wait for the next event, so `await subscription.cancel()` could hang for as long as no event came. The pending sleep is cut short, a request already in flight finishes (except the `getBlock` of `watchBlocks`, whose result is dropped), the filter is uninstalled, and only then does `cancel()` complete; no polling request follows. Differences from viem: `cancel()` waits for `eth_uninstallFilter` (viem's `unwatch` returns at once); a failing uninstall is dropped, as viem drops it; a failing poll still ends the stream with the error (viem reports it to `onError` and keeps polling); a paused subscription keeps polling and buffers. Not breaking for callers that await the cancel; `watchBlocks` and `watchContractEvent` now map the underlying stream, so an error while fetching a block (`eth_getBlockByNumber`) or decoding a log is an error event and the stream stays open (it was closed), while a failing `eth_blockNumber` still ends the `watchBlocks` stream. An invalid `watchContractEvent` argument still arrives as an error event on the stream, not as a throw from the call. The WebSocket subscriptions are unchanged.

- Request sharing stays always on; it is listed as an intentional difference in `docs/viem-mapping.md`.

- `examples/flutter_example` now imports `package:material_ui/material_ui.dart` instead of the deprecated `package:flutter/material.dart` and needs Flutter 3.47.0 or newer.

- Licence: Apache-2.0 from this version (a patent grant is explicit); `LICENSE` is the unmodified Apache License 2.0 text and `NOTICE` names the copyright holder, copyright Cube Algos UG (haftungsbeschränkt). Version 0.1.0 remains MIT, as published. viem's copyright and MIT licence text stay in `THIRD_PARTY_NOTICES.md`. The README now states who the software is not offered to and how support works.

## 0.1.0

First release. Nothing was published or tagged before it.

- Add `stateOverride` (a list of `AccountStateOverride`) to `call`,
  `readContract` and `simulateContract`, as viem's `call({ stateOverride })`.
  Conflicting `state` / `stateDiff` assignments throw
  `StateAssignmentConflictError` / `AccountStateConflictError`.
- Fix: a revert inside an auto-batched `readContract` (`multicallBatch`) now
  keeps its revert data and the decoded `Error(string)` reason on
  `ContractFunctionRevertedError`, as a direct call already did.
- Add `PublicClient.verifyHash` (viem's `verifyHash`): verifies a signature of
  a 32-byte hash for an EOA (ECDSA recovery, no RPC call) or for a deployed
  contract account (ERC-1271 `isValidSignature(bytes32,bytes)` via `eth_call`).
  Takes a hex `String`, `Uint8List` or `Signature`, and works with any
  transport. The legacy `isValidSignature(bytes,bytes)` overload is not
  covered.
- `verifyHash` verifies ERC-6492 signatures from contract accounts that are not
  deployed yet: the factory call is simulated in one deployless `eth_call`
  (a validator written for this package, `tool/erc6492_validator/`), then
  `isValidSignature` is called. A plain signature from an undeployed account,
  a malformed wrapper and a failing factory call are `false`.
- Add `PublicClient.verifySiweMessage` (siwe.dart): verifies an EIP-4361 message
  signed by an EOA, a deployed contract account (ERC-1271, e.g. a Safe) or an
  undeployed one (ERC-6492), through `verifyHash`. The top-level
  `verifySiweMessage` is unchanged: EOA signatures only, no node needed.

### Commits since 0.0.1

 - **REFACTOR**(client): migrate public action extensions to PublicClient.
 - **REFACTOR**(examples): replace a retired dependency in flutter_example with plain Flutter.
 - **REFACTOR**(client): migrate anvil actions to TestClient, remove transitional Client alias.
 - **FIX**(client): keep the revert data on a batched readContract revert.
 - **FEAT**(test-actions): expand anvil test-client action coverage.
 - **FEAT**(transport): implement Transport interface, JSON-RPC layer, HttpTransport.
 - **FEAT**(crypto): implement keccak256, RLP, and EIP-55 address checksum.
 - **FEAT**(siwe): verify SIWE messages from contract accounts.
 - **FEAT**(client): verify ERC-6492 signatures from undeployed accounts in verifyHash.
 - **FEAT**(client): add a verifyHash action with ERC-1271 support.
 - **FEAT**(release): prepare release 1.0: SBOM, licence bundle, changelog and pub score.
 - **FEAT**(client): add stateOverride to call, readContract and simulateContract.
 - **FEAT**(crypto): implement secp256k1 sign/verify/recover and BaseError skeleton.
 - **FEAT**(transport): implement WebSocket, Fallback, Custom, and IPC transports.
 - **FEAT**(codegen): golden-file test harness + cli_example end-to-end proof.
 - **FEAT**(codegen): add GenerateAbi annotation + ABI JSON asset loading.
 - **FEAT**(accounts): add SIWE (Sign-In with Ethereum) utilities.
 - **FEAT**(client): add EIP-5792 batch calls (wallet_sendCalls).
 - **FEAT**(transactions): add a pluggable Kzg interface for EIP-4844.
 - **FEAT**(client): add a dedicated deployContract wallet action.
 - **FEAT**(accounts): add signature verify/recover utilities.
 - **FEAT**(utils): add getContractAddress (CREATE/CREATE2 address computation).
 - **FEAT**(contract): add getContract() runtime contract-instance wrapper.
 - **FEAT**(chain): implement Chain model, built-in chains, base Client.
 - **FEAT**(chain): port viem's ~700 built-in chain definitions.
 - **FEAT**(client): auto-batch readContract calls into multicall.
 - **FEAT**(client): dedupe identical in-flight RPC requests.
 - **FEAT**(transport): add JSON-RPC request batching to HttpTransport.
 - **FEAT**(transport): use eth_subscribe push notifications for watch* actions on WebSocketTransport.
 - **FEAT**(release): generate the SBOM and licence bundle and record the pub score.
 - **FEAT**(tooling): gate dependency licences and ship third-party notices.
 - **FEAT**(client): introduce PublicClient/WalletClient/TestClient hierarchy.
 - **FEAT**(client): implement Block/Transaction/TransactionReceipt/Log models and createPublicClient.
 - **FEAT**(errors): build typed error hierarchy for abi, rpc, transaction, account, ens, and contract domains.
 - **FEAT**(test-actions): implement snapshot/time-control actions.
 - **FEAT**(test-actions): implement impersonation actions.
 - **FEAT**(test-actions): implement anvil state-mutation actions.
 - **FEAT**(client): implement createTestClient.
 - **FEAT**(ens): implement getEnsResolver.
 - **FEAT**(ens): implement getEnsAvatar, getEnsText.
 - **FEAT**(ens): implement getEnsAddress, getEnsName.
 - **FEAT**(ens): implement Universal Resolver client.
 - **FEAT**(ens): implement normalize, wrapping a vendored ens_normalize.
 - **FEAT**(ens): implement namehash.
 - **FEAT**(actions): implement writeContract.
 - **FEAT**(actions): implement sendTransaction.
 - **FEAT**(actions): implement signTransaction.
 - **FEAT**(utils): implement hex/bytes conversion and unit conversion utils.
 - **FEAT**(transactions): implement EIP-7702 transaction serialize/sign/parse.
 - **FEAT**(transactions): implement EIP-1559 transaction serialize/sign/parse.
 - **FEAT**(transactions): implement EIP-2930 transaction serialize/sign/parse.
 - **FEAT**(transactions): implement legacy transaction serialize/sign/parse.
 - **FEAT**(transactions): define TransactionEnvelope model.
 - **FEAT**(client): implement createWalletClient, prepareTransactionRequest, sendRawTransaction.
 - **FEAT**(accounts): implement BIP-39 mnemonic support and BIP-32/44 HD derivation.
 - **FEAT**(accounts): implement EIP-712 signTypedData.
 - **FEAT**(accounts): implement Account model, privateKeyToAccount, signMessage.
 - **FEAT**(actions): implement multicall via Multicall3.
 - **FEAT**(actions): implement readContract/simulateContract and contract event actions.
 - **FEAT**(abi): implement human-readable ABI parser (parseAbi).
 - **FEAT**(abi): implement encodeEventTopics/decodeEventLog.
 - **FEAT**(abi): implement encodeFunctionData/decodeFunctionResult and error codecs.
 - **FEAT**(abi): implement encodeAbiParameters/decodeAbiParameters.
 - **FEAT**(abi): define AbiParameter and AbiItem models.
 - **FEAT**(actions): implement filters, waitForTransactionReceipt, and watchers.
 - **FEAT**(actions): implement gas-estimation and low-level state actions.
 - **FEAT**(actions): implement core public read actions.
 - **FEAT**(transactions): implement EIP-4844 blob transaction structure/serialization.
 - **DOCS**(viem_dart): dartdoc pass across all public subpath entrypoints.

## 0.0.1

- Initial pre-release: transports, chains, client/actions (public, wallet,
  test), ABI encode/decode + human-readable parsing, accounts and signing
  (EIP-191/EIP-712, BIP-39/32), the full Ethereum transaction-type matrix
  (legacy, EIP-2930, EIP-1559, EIP-7702, EIP-4844), ENS resolution, and a
  typed error hierarchy.

**Packaging**

- The published archive leaves out `test/integration/` (anvil-backed tests,
  which need Foundry and a Base fork). The Safe tests there run against the real
  Safe and CoW deployments on Base through the fork; no LGPL code is kept in the
  repository. `THIRD_PARTY_NOTICES.md` ships with the package and reproduces the
  licence texts of the viem-derived chain data, the vendored `ens_normalize` and
  the ENSIP-15 suite.
