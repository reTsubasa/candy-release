#!/usr/bin/env bash

set -euo pipefail
export LC_ALL=C

fail() {
  printf '%s\n' "verify-core-candidate: $*" >&2
  exit 1
}

file_sha() {
  sha256sum "$1" | awk '{ print tolower($1) }'
}

file_size() {
  wc -c < "$1" | tr -d ' '
}

require_file() {
  local path=$1 maximum=$2 size
  [[ -f "$path" && ! -L "$path" ]] || fail "missing regular file: $path"
  size=$(file_size "$path")
  [[ "$size" -gt 0 && "$size" -le "$maximum" ]] || fail "invalid file size: $path"
}

[[ $# -eq 2 ]] || fail "usage: $0 CANDIDATE_TAG CANDIDATE_DIR"

candidate_tag=$1
candidate_dir=$2
script_dir=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
profile_verifier_source="$script_dir/verify-core-profile-contract.sh"

for command in cmp find jq sha256sum tr; do
  command -v "$command" >/dev/null 2>&1 || fail "required command is missing: $command"
done
[[ -d "$candidate_dir" && ! -L "$candidate_dir" ]] || fail "candidate directory is invalid"
[[ -f "$profile_verifier_source" ]] || fail "profile contract verifier is missing"

metadata="$candidate_dir/core-candidate-metadata.json"
require_file "$metadata" 1048576
candidate_schema=$(jq -er '.schema_version' "$metadata") || fail "candidate schema version is missing"
[[ "$candidate_schema" == 4 ]] || fail "unsupported Core candidate schema version: $candidate_schema"

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/candy-core-verify.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
profile_verifier="$work/verify-core-profile-contract.sh"
tr -d '\r' < "$profile_verifier_source" > "$profile_verifier"
sh "$profile_verifier" full "$metadata" || fail "candidate profile contract mismatch"

version=$(jq -er '.core.version' "$metadata")
source_commit=$(jq -er '.source.commit' "$metadata")
commit12=${source_commit:0:12}
[[ "$candidate_tag" == "candidate-core-v$version-$commit12" ]] || fail "candidate tag does not match metadata"
[[ "$candidate_tag" =~ ^candidate-core-v[0-9]+\.[0-9]+\.[0-9]+-[0-9a-f]{12}$ ]] || fail "invalid candidate tag"

expected_keys='["appearance_profiles","artifacts","cloud_abi","core","internal_appearance_profiles","release_kind","schema_version","source","targets","unsigned"]'
jq -e --arg version "$version" --arg commit "$source_commit" --argjson expected_keys "$expected_keys" '
  (keys | sort) == $expected_keys and
  .schema_version == 4 and .release_kind == "candy-core-unsigned-candidate" and .unsigned == true and
  .source == {repository:"reTsubasa/candy-core",commit:$commit} and
  .core == {version:$version} and
  ($version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and
  ($commit | test("^[0-9a-f]{40,64}$")) and
  ([.targets[].rust_target] | sort) == ["aarch64-unknown-linux-musl","armv7-unknown-linux-musleabihf","x86_64-unknown-linux-musl"] and
  ([.cloud_abi[].rust_target] | sort) == ["aarch64-unknown-linux-gnu","x86_64-unknown-linux-gnu"] and
  (.targets | length) == 3 and (.cloud_abi | length) == 2 and (.artifacts | length) == 15 and
  all(.targets[];
    (. | keys | sort) == ["architecture","artifacts","libc","os","rust_target"] and
    .os == "linux" and .libc == "musl" and (.artifacts | length) == 3) and
  all(.cloud_abi[];
    (. | keys | sort) == ["architecture","artifacts","libc","os","role","rust_target"] and
    .os == "linux" and .libc == "glibc" and .role == "cloud-abi" and (.artifacts | length) == 3) and
  all(.artifacts[];
    (.name | test("^[A-Za-z0-9][A-Za-z0-9._-]*$")) and
    (.sha256 | test("^[0-9a-f]{64}$")) and
    (.size_bytes | type == "number" and floor == . and . > 0)) and
  ([.artifacts[].name] | unique | length) == 15
' "$metadata" >/dev/null || fail "candidate metadata contract mismatch"

jq -S '[.targets[].artifacts[], .cloud_abi[].artifacts[]] | sort_by(.name)' "$metadata" > "$work/nested-artifacts.json"
jq -S '.artifacts | sort_by(.name)' "$metadata" > "$work/global-artifacts.json"
cmp "$work/nested-artifacts.json" "$work/global-artifacts.json" >/dev/null || fail "candidate artifact indexes disagree"

: > "$work/expected-assets"
jq -r '.artifacts[].name' "$metadata" | sort > "$work/expected-assets"
printf '%s\n' core-candidate-metadata.json >> "$work/expected-assets"
sort -o "$work/expected-assets" "$work/expected-assets"
find "$candidate_dir" -mindepth 1 -maxdepth 1 -type f -exec basename {} \; | sort > "$work/actual-assets"
cmp "$work/expected-assets" "$work/actual-assets" >/dev/null || fail "unexpected candidate asset set"
[[ -z "$(find "$candidate_dir" -mindepth 1 -maxdepth 1 ! -type f -print -quit)" ]] || fail "candidate contains a non-file asset"

while IFS=$'\t' read -r name expected_sha expected_size; do
  path="$candidate_dir/$name"
  require_file "$path" 134217728
  [[ "$(file_sha "$path")" == "$expected_sha" ]] || fail "candidate SHA mismatch: $name"
  [[ "$(file_size "$path")" == "$expected_size" ]] || fail "candidate size mismatch: $name"
done < <(jq -r '.artifacts[] | [.name,.sha256,.size_bytes] | @tsv' "$metadata")

printf '%s\n' "Verified Core candidate $candidate_tag: 15 payload assets plus core-candidate-metadata.json"
