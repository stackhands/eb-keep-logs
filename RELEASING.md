# Releasing

The [release guide](https://github.com/stackhands/.github/blob/main/RELEASING.md) has the steps.
`main` takes changes from pull requests only, so a release gets a branch `chore/release-X.Y.Z`.
The release stays a draft until a person publishes it.

## Before the version moves

These sentences describe the previous release:

- `README.md`: what `main` has and the latest release lacks.
- `docs/orgmode/howto/install.org`: the `"Release <version> runs"` rows.
- `docs/orgmode/reference/cli.org`: the example of `--version`.

## Before the draft is published

The same commit gives the same bytes with Zig 0.17.1.
A local build of the tag therefore checks the published binary:

```sh
zig build -Drelease=true -Dcommit=COMMIT -Dtarget=x86_64-linux-musl
```

`COMMIT` is the first 7 characters of the tagged commit.
The SHA-256 of the build equals the one in `SHA256SUMS`.
Take Zig from ziglang.org, as the workflow does.
The same version from conda-forge, which the pixi environment `docs` has, gives a binary with another checksum.

## After the release

A site that keeps an EasyBuild recipe for eb-keep-logs changes the version and the checksums in it, and installs it once as a test.
