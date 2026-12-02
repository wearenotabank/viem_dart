import 'dart:io';

import 'package:test/test.dart';
import 'package:viem_dart_tooling/src/workspace.dart';

/// The `## 0.2.0` notes of the root and the package changelog: both carry the
/// same release-critical entries, so a reader of pub.dev and a reader of the
/// repository are told the same thing.
void main() {
  final root = findWorkspaceRoot(Directory.current);

  String section(String path) {
    final text = File('${root.path}/$path').readAsStringSync();
    final start = text.indexOf('\n## 0.2.0\n');
    expect(start, isNonNegative, reason: '$path has no `## 0.2.0` heading');
    final next = text.indexOf('\n## ', start + 1);
    return text.substring(start, next == -1 ? text.length : next);
  }

  for (final path in ['CHANGELOG.md', 'packages/viem_dart/CHANGELOG.md']) {
    group(path, () {
      late final notes = section(path);

      test('marks the decodeEventLog default as breaking', () {
        expect(
          notes,
          contains('- **Breaking:** `decodeEventLog` takes `strict`'),
        );
      });

      test('tells callers to regenerate reads, events and writes', () {
        expect(notes, contains('regenerate every `@GenerateAbi` output'));
      });

      test('records the change to Apache-2.0 and the holder', () {
        expect(notes, contains('copyright Cube Algos UG'));
        expect(notes, contains('Apache-2.0 from this version'));
        expect(notes, contains('Version 0.1.0 remains MIT'));
      });
    });
  }

  test('the release guide says 0.2.0 is versioned on development', () {
    final guide = File('${root.path}/docs/release.md').readAsStringSync();
    expect(guide, contains('Do not run `melos version` on the release branch'));
  });
}
