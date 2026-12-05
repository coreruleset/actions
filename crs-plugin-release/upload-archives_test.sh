#!/usr/bin/env bash
# Self-check for upload-archives.sh, using a stubbed `gh`.
# Run: ./crs-plugin-release/upload-archives_test.sh

set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="${here}/upload-archives.sh"
failures=0
workdir=$(mktemp -d)
trap 'rm -rf "${workdir}"' EXIT

stubs="${workdir}/stubs"
mkdir -p "${stubs}"

# `gh release download -R <repo> --archive <fmt> -D <dir> -- <tag>` writes
# <repo>-<tag>.<fmt>, like the real one; `gh release upload` copies its files to
# ${STUB_STATE}/uploaded. STUB_GH_MODE picks a failure:
#   fail-tar  leaves a partial tar.gz behind and exits 1, as a reset connection does
#   corrupt   exits 0 with a truncated zip
#   extra     also writes an unexpected file
#   immutable the upload is refused, as on a release with immutable releases on
cat >"${stubs}/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
printf '%s\n' "$*" >>"${STUB_STATE}/gh_args"
if [ "${2}" = upload ]; then
  shift 6 # release upload -R <repo> --clobber --
  if [ "${STUB_GH_MODE:-}" = immutable ]; then
    echo "HTTP 422: Cannot upload assets to an immutable release." >&2
    exit 1
  fi
  mkdir -p "${STUB_STATE}/uploaded"
  cp "${@:2}" "${STUB_STATE}/uploaded/"
  exit 0
fi
repo=${4} format=${6} dir=${8} tag=${10}
name="${repo#*/}-${tag#v}"
src="${STUB_STATE}/src/${name}"
mkdir -p "${src}"
echo 'SecRule ARGS "@rx x" "id:9500001,phase:2,pass"' >"${src}/plugin-before.conf"
case "${format}" in
  zip) (cd "${STUB_STATE}/src" && zip -qr "${dir}/${name}.zip" "${name}") ;;
  tar.gz)
    if [ "${STUB_GH_MODE:-}" = fail-tar ]; then
      printf 'partial' >"${dir}/${name}.tar.gz"
      echo "stub gh: connection reset" >&2
      exit 1
    fi
    tar -czf "${dir}/${name}.tar.gz" -C "${STUB_STATE}/src" "${name}" ;;
esac
if [ "${STUB_GH_MODE:-}" = corrupt ] && [ "${format}" = zip ]; then
  head -c 20 "${dir}/${name}.zip" >"${dir}/cut" && mv "${dir}/cut" "${dir}/${name}.zip"
fi
if [ "${STUB_GH_MODE:-}" = extra ]; then
  touch "${dir}/stray.txt"
fi
STUB
chmod +x "${stubs}/gh"

fail() {
  echo "FAIL: ${1}"
  failures=$((failures + 1))
}

# Runs upload-archives.sh, with the gh stub above on PATH, in a fresh sandbox
# ${workdir}/<name>: it downloads both archives of release <tag> into ${out},
# checks them and uploads them back. <mode> becomes STUB_GH_MODE.
# Sets: status (exit code), stdout (what it printed), out, STUB_STATE.
run_upload_archives() {
  local name=${1} mode=${2} tag=${3}
  export STUB_STATE="${workdir}/${name}"
  export STUB_GH_MODE="${mode}"
  mkdir -p "${STUB_STATE}"
  out="${STUB_STATE}/out"
  stdout=$(PATH="${stubs}:${PATH}" "${script}" "${tag}" coreruleset/fake-bot-plugin "${out}" 2>"${STUB_STATE}/stderr")
  status=$?
}

# happy path: both archives, path printed, real tag and repo passed through
run_upload_archives ok "" v1.1.0
[ "${status}" -eq 0 ] || fail "ok: exit ${status}: $(cat "${STUB_STATE}/stderr")"
[ "${stdout}" = "${out}" ] || fail "ok: printed '${stdout}', want '${out}'"
[ -s "${out}/fake-bot-plugin-1.1.0.zip" ] || fail "ok: zip missing"
[ -s "${out}/fake-bot-plugin-1.1.0.tar.gz" ] || fail "ok: tar.gz missing"
grep -qx 'release download -R coreruleset/fake-bot-plugin --archive zip -D .* -- v1.1.0' "${STUB_STATE}/gh_args" ||
  fail "ok: zip not requested for the tag: $(cat "${STUB_STATE}/gh_args")"
grep -qx 'release download -R coreruleset/fake-bot-plugin --archive tar.gz -D .* -- v1.1.0' "${STUB_STATE}/gh_args" ||
  fail "ok: tar.gz not requested for the tag"
grep -qx 'release upload -R coreruleset/fake-bot-plugin --clobber -- v1.1.0 .*' "${STUB_STATE}/gh_args" ||
  fail "ok: archives not uploaded to the release"
for f in fake-bot-plugin-1.1.0.zip fake-bot-plugin-1.1.0.tar.gz; do
  cmp -s "${out}/${f}" "${STUB_STATE}/uploaded/${f}" || fail "ok: uploaded ${f} differs from the one to be attested"
done

# empty tag: the caller is not wired to a release event
run_upload_archives notag "" ""
[ "${status}" -ne 0 ] || fail "notag: should fail without a tag"
[ ! -e "${STUB_STATE}/gh_args" ] || fail "notag: gh should not be called"
grep -q "release: published" "${STUB_STATE}/stderr" || fail "notag: message should name the trigger"

# gh fails mid-transfer: no success, nothing printed for the attest step
run_upload_archives failtar fail-tar v1.1.0
[ "${status}" -ne 0 ] || fail "failtar: should fail when gh fails"
[ -z "${stdout}" ] || fail "failtar: printed '${stdout}' after a failed download"
[ ! -e "${STUB_STATE}/uploaded" ] || fail "failtar: uploaded after a failed download"

# gh exits 0 but the archive is truncated
run_upload_archives corrupt corrupt v1.1.0
[ "${status}" -ne 0 ] || fail "corrupt: should reject an archive that does not open"
[ -z "${stdout}" ] || fail "corrupt: printed '${stdout}' for a corrupt archive"
[ ! -e "${STUB_STATE}/uploaded" ] || fail "corrupt: uploaded a corrupt archive"

# the release refuses new assets
run_upload_archives immutable immutable v1.1.0
[ "${status}" -ne 0 ] || fail "immutable: should fail when the upload is refused"
[ -z "${stdout}" ] || fail "immutable: printed '${stdout}', so the archives would still be attested"
grep -q "immutable releases" "${STUB_STATE}/stderr" || fail "immutable: message should name immutable releases"

# anything beyond the two archives would be attested by the glob
run_upload_archives extra extra v1.1.0
[ "${status}" -ne 0 ] || fail "extra: should reject unexpected files"
grep -q "stray.txt" "${STUB_STATE}/stderr" || fail "extra: message should list what was found"

if [ "${failures}" -gt 0 ]; then
  echo "${failures} failure(s)"
  exit 1
fi
echo "upload-archives.sh: all checks passed"
