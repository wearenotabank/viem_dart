# Security Policy

This policy covers `viem_dart`: the Dart package in `packages/viem_dart/` (signing, hashing,
encoding and decoding for EVM wallets and clients) and the code generator in
`packages/viem_dart_builders/`. It is an open-source library under the Apache-2.0 licence,
maintained by the [wearenotabank](https://github.com/wearenotabank) organisation.

`viem_dart` is free and open-source software, and its maintaining company, Cube Algos UG
(haftungsbeschränkt), is its open-source software steward within the meaning of Regulation (EU)
2024/2847 (the Cyber Resilience Act). Security reports are handled on a best-effort basis.

## Supported versions

When a fix is made, it is made for the versions below and for nothing older. A fix is not
guaranteed.

| What | Which versions receive a fix, when one is made |
| --- | --- |
| `viem_dart` (tag `viem_dart-vX.Y.Z`) | the latest release, and the latest release of the previous minor version |
| `viem_dart_builders` | the same release train as `viem_dart` |

Until the next minor version, a fix is made for the latest commit on `development`.

## Report a vulnerability privately

**Use GitHub private vulnerability reporting.** On the repository's **Security** tab, choose
**Report a vulnerability** (<https://github.com/wearenotabank/viem_dart/security/advisories/new>).
The report is visible only to the maintainer, and a fix can be prepared in a private fork before
it is disclosed.

Do not disclose a suspected vulnerability in a public issue, pull request, discussion or comment
before a fix is available and a disclosure date is agreed.

Include as much of the following as you can:

- the affected function, file or workflow, and the version or commit;
- a description of the impact and who could be affected, for example a wrong signature, a wrong
  hash, a wrongly decoded value, or a private key or seed reaching a log or an error message;
- clear reproduction steps or a minimal proof of concept;
- any conditions required to exploit the issue;
- a suggested mitigation, if you have one.

Leave secrets, private keys, seed phrases, credentials and other people's personal data out of the
report. Use throwaway test keys.

## What to expect

- Best effort: **no response time and no deadline is promised.**
- Validation and scoping, and, where a fix is made, a disclosure date agreed with you. What happens after your
  report, and how a fix and an advisory reach people, is in
  [`docs/vulnerability-policy.md`](docs/vulnerability-policy.md).
- Credit in the advisory and the release notes **only if you agree** (Art. 6(1)(a) GDPR). You can
  withdraw that consent at any time by writing on the advisory; what was published until then remains lawful.
- Coordinated disclosure, and an advisory and a CVE once a fix is released.
- **No bounty.** There is no bug bounty or other payment for a report.

## Reports to authorities

From 11 December 2027 the Regulation requires an open-source software steward to report an
actively exploited vulnerability, and it is then reported through the single reporting platform
(Art. 24 and Art. 14(1)). Before that date a report may be made voluntarily (Art. 15).

## Good-faith research

The maintainer will not treat research that stays within these limits as hostile:

- test against your own keys, a local node such as `anvil`, a fork or a testnet, never against
  funds or accounts that belong to someone else;
- do not run an exploit against a live network or a service you do not own;
- do not read, change or delete data that is not yours, or disrupt anyone's use of a service;
- stop at the first proof that the issue exists, and do not keep or pass on any data you reached.

If a test could affect other people or systems, stop and send a private report first.

A flaw in [viem](https://github.com/wevm/viem) itself, which this library follows, belongs to
viem's own [security policy](https://github.com/wevm/viem/security/policy); tell the maintainer as well if
`viem_dart` is affected.
