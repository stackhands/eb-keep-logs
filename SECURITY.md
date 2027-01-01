# Security policy

## Supported versions

Security fixes apply to the latest tagged release (`vX.Y.Z`) on `main`.

## Trust boundaries

- `eb-keep-logs` reads EasyBuild, Lmod, and `XALT` logs and may copy or
  compress them. Those logs can contain command lines, paths, and account
  names. Treat a log tree as private input.
- Run the tool under the build account responsible for the log tree, with
  least-privilege credentials and without unrelated secrets in the
  environment.
- Treat release tags, commit signatures, and `build.zig.zon` dependency hashes
  as part of the security surface.

## Reporting a vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Email the maintainer privately at [rgoswami@ieee.org](mailto:rgoswami@ieee.org)
with the affected version/tag or commit SHA, a minimal reproducer, and the
observed impact. Omit credentials and private site configuration.

## Response targets

- **Acknowledgment:** within 2 business days
- **Initial triage and severity assessment:** within 5 business days
- **Critical / High vulnerabilities:** patched, tagged (`security(...)`), and
  documented in `CHANGELOG.md` as a top priority

## Safe harbor

We will not pursue legal action against good-faith security research that avoids degrading service availability or exfiltrating user data.
