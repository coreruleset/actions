# crs-plugin-release

Uploads the source archives of a CRS plugin release as release assets and attests them with
[build provenance](https://github.com/actions/attest-build-provenance), so anyone downloading a
plugin can check where it came from before loading its rules. CRS releases attest their archives
the same way since [coreruleset#4750](https://github.com/coreruleset/coreruleset/pull/4750).

The zip and tar.gz archives GitHub generates for the release are downloaded and uploaded back as
assets, not rebuilt: a rebuilt archive embeds different mtimes and permissions.

The assets are what gets attested, not the generated archives. GitHub promises that generated
archives keep their **contents** for a tag that does not move, but not their bytes: the
compression settings can change, with at least six months' notice
([docs](https://docs.github.com/en/repositories/working-with-files/using-files/downloading-source-code-archives)),
and every attestation of the old bytes would stop matching. An uploaded asset is served as
uploaded.

## Usage

Plugin repositories call the reusable workflow, not the action: the workflow's path is what
verification pins (see below). Add `.github/workflows/release.yaml`:

```yaml
name: Release

on:
  release:
    types: [published]

permissions: {}

jobs:
  attest:
    permissions:
      contents: write
      id-token: write
      attestations: write
    uses: coreruleset/actions/.github/workflows/crs-plugin-release.yaml@<sha> # pin@crs-plugin-release-v<semantic-version>
```

The `permissions` block is required. A called workflow can only use what its caller grants, and
`id-token: write` is never granted by default. `contents: write` is for uploading the assets.

The assets are added after the release is published, so the repository must not have
[immutable releases](https://docs.github.com/en/code-security/supply-chain-security/understanding-your-software-supply-chain/immutable-releases)
enabled: they refuse new assets once a release is published, and the workflow fails.

Only releases published after this workflow is added are attested. To attest a plugin that has
no attested release yet, publish a new one.

## Verifying

```bash
curl -fsSLO https://github.com/<owner>/<plugin>/releases/download/<tag>/<plugin>-<version>.tar.gz
gh attestation verify <plugin>-<version>.tar.gz \
  --repo <owner>/<plugin> \
  --signer-workflow coreruleset/actions/.github/workflows/crs-plugin-release.yaml \
  --source-ref refs/tags/<tag>
```

`<version>` is the tag without its leading `v`. Download the release **asset**, as above or with
`gh release download <tag> --pattern '*.tar.gz'`. The generated archives behind the "Source code"
links verify today, but stop verifying if GitHub changes their compression. The API's
`tarball_url` / `zipball_url` are packed differently and never verify.

- `--repo` checks that the attestation was made for that plugin repository.
- `--signer-workflow` checks that it was made by this workflow and not some other workflow in the
  plugin repository. This matters most for third-party plugins, where the repository owner
  controls every other workflow.
- `--source-ref` ties it to the tag you asked for.

## What this does and does not say

Provenance says which repository, commit and workflow produced an archive. It does not say the
rules are safe or reviewed. The [plugin registry](https://github.com/coreruleset/plugin-registry)
records rule ID range allocation and review status, which is not a code audit either.

## Inputs

| input          | required | default                                | description                                     |
| -------------- | -------- | -------------------------------------- | ----------------------------------------------- |
| `tag`          | no       | `${{ github.event.release.tag_name }}` | Release tag whose archives are attested.        |
| `github_token` | no       | `${{ github.token }}`                  | Token used to download and upload the archives. |

The workflow takes no inputs.

## Outputs

| output            | description             |
| ----------------- | ----------------------- |
| `attestation-url` | URL of the attestation. |
