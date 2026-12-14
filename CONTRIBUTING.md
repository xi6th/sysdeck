# Contributing to Sysdeck

Thanks for helping. This guide covers how to set up, what a good change looks
like, and how it gets reviewed.

By taking part you agree to the [Code of Conduct](CODE_OF_CONDUCT.md). Your
contributions are released under the [MIT licence](LICENSE).

## Ways to help

- **Report a bug.** Use the bug template and include your OS, Flutter version and
  how Docker is reached (socket path, rootless, remote host).
- **Suggest a feature.** Describe the job you are trying to do, not only the
  button you want.
- **Fix something.** Issues labelled `good first issue` are a gentle start.
- **Improve the docs.** Typos, missing steps and unclear wording all count.

For security problems, do not open a public issue. See [SECURITY.md](SECURITY.md).

## Set up

```sh
flutter pub get
flutter run -d linux
```

You need Flutter 3.44.6 (Dart `^3.12.2`), the version CI uses. Newer Flutter
releases deprecate `package:flutter/material.dart`, so analyze may report
extra notices until the project moves to the new import. See the README's
[Development](README.md#development) section for Linux build packages. A running
Docker daemon is useful but not required: the test suite uses fakes.

## Before you open a pull request

```sh
flutter analyze        # must report no issues
flutter test           # must pass
```

Then check that the change:

1. **Has tests.** Prefer fakes (`test/fakes.dart`) over a real daemon. Opt-in
   suites that use the real daemon must skip themselves unless an environment
   variable is set, and must only touch resources they create.
2. **Keeps the layout intact** at 375, 768 and 1440 px, in light and dark.
3. **Works with the keyboard** and shows a visible focus ring.
4. **Never writes, logs or stores credentials.** Registry logins live in memory
   only. Do not paste real tokens, usernames or hostnames into tests, fixtures,
   issues or screenshots.
5. **Asks before it destroys.** Anything that stops, removes, kills, mounts or
   prunes needs a confirmation that names the target.

## Code conventions

- **State:** one Cubit per feature with an immutable state class in `lib/state`.
  Keep mutable internals private and publish through `emit`.
- **Machine access:** put anything that touches the OS or runs a program behind
  an interface in `lib/data`, with an `*_io.dart` implementation, an
  `*_stub.dart` for other platforms, and a fake in tests.
- **UI:** use theme tokens (`context.status`, `context.accentText`) and
  `cardDecoration`; reuse `Callout`, `SelectMenu`, `StatusPill` and the skeletons
  before adding a widget. Extract a widget only when a pattern repeats.
- **Dependencies:** avoid adding packages. If you must, say why in the pull
  request and add its licence to `THIRD_PARTY_NOTICES.md`.
- **Text:** plain, specific, sentence case. Error messages say what happened and
  what to try.

## Commits and pull requests

- Keep a pull request to one topic. Small is easier to review.
- Write the commit subject in the imperative: "Add volume prune preview".
- Explain the why in the description, and attach a screenshot for UI changes.
- Update `CHANGELOG.md` under **Unreleased** for anything a user would notice.
- Update the README when behaviour or setup changes.

A maintainer will review, may ask for changes, and merges once CI is green.

## Releasing (maintainers)

Releases are built and published by `.github/workflows/release.yml` when a tag
is pushed. It checks that the tag matches `pubspec.yaml`, runs analyze and the
tests, builds the `.deb`, and publishes it with a `SHA256SUMS` file and the
matching `CHANGELOG.md` section as the release notes.

**Choose the version and channel**

| Tag | `version:` in `pubspec.yaml` | GitHub |
| --- | --- | --- |
| `v1.2.0-alpha.1` | `1.2.0-alpha.1+1` | Pre-release |
| `v1.2.0-beta.1` | `1.2.0-beta.1+1` | Pre-release |
| `v1.2.0-rc.1` | `1.2.0-rc.1+1` | Pre-release |
| `v1.2.0` | `1.2.0+1` | Latest |

Bump **major** for breaking changes (saved settings or connections that stop
loading), **minor** for new features, **patch** for fixes. Any other suffix is
refused by the workflow and by `tool/package_deb.sh`.

**Steps**

1. Add a `## [1.2.0-beta.1]` heading to `CHANGELOG.md` with the notes (move them
   out of **Unreleased**). A stable release can summarise its betas.
2. Set `version:` in `pubspec.yaml` and commit both.
3. Optionally build the `.deb` yourself (`flutter build linux --release &&
   bash tool/package_deb.sh`) and smoke-test it on a clean machine.
4. Tag and push: `git tag v1.2.0-beta.1 && git push origin v1.2.0-beta.1`.
5. Check the Releases page: the `.deb`, `SHA256SUMS`, and the right badge
   (Pre-release or Latest).

A release cannot be moved: if something is wrong, ship the next number
(`-beta.2`, or a patch) rather than re-tagging.
