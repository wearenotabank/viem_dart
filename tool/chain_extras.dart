// Fills `Chain.blockTime` and `Chain.baseFeeMultiplier` in
// `packages/viem_dart/lib/src/chain/chains.dart` from a checkout of viem
// (https://github.com/wevm/viem, MIT License): exactly the chains whose
// definition in `src/chains/definitions/` (including `skale/`) declares a
// top-level `blockTime` or a numeric `fees.baseFeeMultiplier`, itself or
// through a shared `...chainConfig` spread (OP Stack, zkSync, Celo, Tempo and
// any other `src/<family>/chainConfig.ts`); a value the definition declares
// itself wins over the spread one, as in the object spread.
//
// Usage (from the repository root):
//
//     dart tool/chain_extras.dart <path to a viem checkout> [chains.dart]
//     dart format packages/viem_dart/lib/src/chain/chains.dart
//
// Re-running is safe: lines this script wrote earlier are replaced, so the
// result depends only on the viem checkout. It reads the definitions as text
// and needs no dependency. Chains viem declares by spreading another chain
// (for example `basePreconf`) carry no own value and are left alone; a viem
// chain missing from `chains.dart` is reported.
import 'dart:io';

const _defaultChains = 'packages/viem_dart/lib/src/chain/chains.dart';

void main(List<String> args) {
  if (args.isEmpty || args.length > 2) {
    stderr.writeln(
      'usage: dart tool/chain_extras.dart <viem checkout> [chains.dart]',
    );
    exit(64);
  }
  final definitions = Directory('${args[0]}/src/chains/definitions');
  if (!definitions.existsSync()) {
    stderr.writeln('not a viem checkout: ${definitions.path} is missing');
    exit(66);
  }
  final chainsFile = File(args.length > 1 ? args[1] : _defaultChains);
  var source = chainsFile.readAsStringSync();

  final blockTimes = <String, int>{};
  final multipliers = <String, String>{};
  final files =
      definitions
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.ts'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final configPattern = RegExp(
    r"^import \{ chainConfig \} from '((?:\.\./)+)([\w/-]+)/chainConfig\.js'",
    multiLine: true,
  );
  final spreadPattern = RegExp(r'^  \.\.\.chainConfig,', multiLine: true);
  final exportPattern = RegExp(r'^export const (\w+) =', multiLine: true);
  final blockTimePattern = RegExp(r'^  blockTime: ([\d_]+),', multiLine: true);
  final feesPattern = RegExp(
    r'^  fees: \{(.*?)^  \},?',
    multiLine: true,
    dotAll: true,
  );
  final multiplierPattern = RegExp(r'baseFeeMultiplier: ([\d.]+),');
  // The shared configs a definition may spread: `src/<family>/chainConfig.ts`.
  final srcRoot = definitions.parent.parent;
  final configCache = <String, ({int? blockTime, String? multiplier})>{};
  ({int? blockTime, String? multiplier}) config(String family) =>
      configCache.putIfAbsent(family, () {
        final file = File('${srcRoot.path}/$family/chainConfig.ts');
        if (!file.existsSync()) return (blockTime: null, multiplier: null);
        final text = file.readAsStringSync();
        final start = text.indexOf(
          RegExp(r'^export const chainConfig = ', multiLine: true),
        );
        final block = start < 0 ? '' : text.substring(start);
        final time = blockTimePattern.firstMatch(block);
        final fees = feesPattern.firstMatch(block);
        final multiplier = fees == null
            ? null
            : multiplierPattern.firstMatch(fees.group(1)!);
        return (
          blockTime: time == null
              ? null
              : int.parse(time.group(1)!.replaceAll('_', '')),
          multiplier: multiplier?.group(1),
        );
      });
  for (final file in files) {
    final text = file.readAsStringSync();
    final configImport = configPattern.firstMatch(text);
    final exports = exportPattern.allMatches(text).toList();
    for (var i = 0; i < exports.length; i++) {
      final end = i + 1 < exports.length ? exports[i + 1].start : text.length;
      final block = text.substring(exports[i].start, end);
      final name = exports[i].group(1)!;
      if (configImport != null && spreadPattern.hasMatch(block)) {
        final shared = config(configImport.group(2)!);
        if (shared.blockTime != null) blockTimes[name] = shared.blockTime!;
        if (shared.multiplier != null) multipliers[name] = shared.multiplier!;
      }
      final blockTime = blockTimePattern.firstMatch(block);
      if (blockTime != null) {
        blockTimes[name] = int.parse(blockTime.group(1)!.replaceAll('_', ''));
      }
      final fees = feesPattern.firstMatch(block);
      final multiplier = fees == null
          ? null
          : multiplierPattern.firstMatch(fees.group(1)!);
      if (multiplier != null) multipliers[name] = multiplier.group(1)!;
    }
  }

  // Drop what an earlier run wrote, so a value viem no longer declares goes.
  source = source.replaceAll(RegExp(r'\n  blockTime: [^\n]*'), '');
  source = source.replaceAll(RegExp(r'\n  baseFeeMultiplier: [^\n]*'), '');

  final missing = <String>[];
  final names = {...blockTimes.keys, ...multipliers.keys}.toList()..sort();
  for (final name in names) {
    final start = RegExp(
      '^final Chain ${RegExp.escape(name)} = Chain\\(\$',
      multiLine: true,
    ).firstMatch(source);
    if (start == null) {
      missing.add(name);
      continue;
    }
    final close = source.indexOf('\n);\n', start.end);
    var entry = source.substring(start.end, close);
    if (blockTimes.containsKey(name)) {
      entry +=
          '\n  blockTime: const Duration(milliseconds: ${blockTimes[name]}),';
    }
    if (multipliers.containsKey(name)) {
      entry += '\n  baseFeeMultiplier: ${multipliers[name]},';
    }
    source = source.replaceRange(start.end, close, entry);
  }
  chainsFile.writeAsStringSync(source);
  stdout.writeln(
    '${blockTimes.length} blockTime, ${multipliers.length} baseFeeMultiplier '
    'from ${files.length} files; not in ${chainsFile.path}: '
    '${missing.isEmpty ? 'none' : missing.join(', ')}',
  );
}
