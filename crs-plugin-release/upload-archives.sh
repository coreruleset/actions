#!/usr/bin/env bash
# Downloads the zip and tar.gz source archives GitHub generates for a release
# and uploads them back to the release as assets, so they can be attested.
#
# GitHub promises that generated archives keep their contents, not their bytes:
# their compression can change, which would break any attestation of them.
# Release assets are stored as uploaded, so their digests stay valid.
#
# The archives are fetched rather than rebuilt: an archive built here would
# embed different mtimes and permissions than the one people know as the
# release's source.
#
# Usage: upload-archives.sh <tag> <owner/repo> <dir>
# Prints <dir>, which holds exactly the two uploaded archives.

set -euo pipefail

usage="usage: upload-archives.sh <tag> <owner/repo> <dir>"
tag=${1:-}
repo=${2:?${usage}}
dir=${3:?${usage}}

if [ -z "${tag}" ]; then
  echo "::error::No release tag. Call this from a workflow triggered on 'release: published', or pass 'tag'." >&2
  exit 1
fi

mkdir -p "${dir}"

for format in zip tar.gz; do
  gh release download -R "${repo}" --archive "${format}" -D "${dir}" -- "${tag}"
done

shopt -s nullglob
zips=("${dir}"/*.zip)
tars=("${dir}"/*.tar.gz)
all=("${dir}"/*)
# the attest step takes everything in ${dir}, so anything else here would be attested too
if [ ${#zips[@]} -ne 1 ] || [ ${#tars[@]} -ne 1 ] || [ ${#all[@]} -ne 2 ]; then
  echo "::error::Expected one .zip and one .tar.gz in ${dir}, found: ${all[*]##*/}" >&2
  exit 1
fi

# gh exits 0 on some truncated transfers; never publish an archive that does not open
unzip -tq "${zips[0]}" >/dev/null
gzip -t "${tars[0]}"

# --clobber so a re-run of a failed job replaces what an earlier attempt uploaded;
# -- so a tag can never be read as an option
if ! gh release upload -R "${repo}" --clobber -- "${tag}" "${all[@]}"; then
  echo "::error::Could not upload the archives to release ${tag}. With immutable releases enabled, assets cannot be added after publishing." >&2
  exit 1
fi

echo "${dir}"
