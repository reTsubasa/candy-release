#!/bin/sh

set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
verifier=$root/.github/scripts/verify-historical-meta-core.sh
temporary=$(mktemp -d "${TMPDIR:-/tmp}/candy-history-meta-core-test.XXXXXX")
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

mirror="$temporary/mirror"
version_dir="$mirror/0.3.5"
mkdir -p "$version_dir"
printf '%s\n' 'historical fixture binary' >"$version_dir/candy-core-0.3.5-linux-amd64"
(
  cd "$version_dir"
  sha256sum candy-core-0.3.5-linux-amd64 >SHA256SUMS
)

jq -n \
  --arg size "$(wc -c <"$version_dir/candy-core-0.3.5-linux-amd64" | tr -d ' ')" \
  --arg digest "sha256:$(sha256sum "$version_dir/candy-core-0.3.5-linux-amd64" | awk '{ print $1 }')" \
  --arg sums_size "$(wc -c <"$version_dir/SHA256SUMS" | tr -d ' ')" \
  --arg sums_digest "sha256:$(sha256sum "$version_dir/SHA256SUMS" | awk '{ print $1 }')" '
    {
      schema_version: 1,
      kind: "historical-meta-core-mirror",
      source_repository: "reTsubasa/candy-meta-core",
      source_tag: "candy-core-0.3.5",
      source_target_commitish: "d5978fb38f603f33bd923a42bcbed5fb2eaced47",
      source_prerelease: true,
      assets: [
        {
          name: "candy-core-0.3.5-linux-amd64",
          size: ($size | tonumber),
          digest: $digest,
          source_url: "https://github.com/reTsubasa/candy-meta-core/releases/download/candy-core-0.3.5/candy-core-0.3.5-linux-amd64"
        },
        {
          name: "SHA256SUMS",
          size: ($sums_size | tonumber),
          digest: $sums_digest,
          source_url: "https://github.com/reTsubasa/candy-meta-core/releases/download/candy-core-0.3.5/SHA256SUMS"
        }
      ]
    }
  ' >"$version_dir/historical-release-provenance.json"

"$verifier" "$mirror"

expect_rejected() {
  label=$1
  if "$verifier" "$mirror" >"$temporary/$label.out" 2>&1; then
    printf 'invalid historical mirror was accepted: %s\n' "$label" >&2
    exit 1
  fi
}

cp "$version_dir/candy-core-0.3.5-linux-amd64" "$temporary/original"
printf 'x' >>"$version_dir/candy-core-0.3.5-linux-amd64"
expect_rejected tampered-asset
cp "$temporary/original" "$version_dir/candy-core-0.3.5-linux-amd64"

printf 'x' >"$version_dir/extra"
expect_rejected extra-asset
rm "$version_dir/extra"

mv "$version_dir/SHA256SUMS" "$temporary/SHA256SUMS"
ln -s "$temporary/SHA256SUMS" "$version_dir/SHA256SUMS"
expect_rejected symlink-asset
rm "$version_dir/SHA256SUMS"
mv "$temporary/SHA256SUMS" "$version_dir/SHA256SUMS"

cp "$version_dir/historical-release-provenance.json" "$temporary/provenance"
jq '.source_url = "https://example.invalid/archive"' \
  "$temporary/provenance" >"$version_dir/historical-release-provenance.json"
expect_rejected wrong-source
cp "$temporary/provenance" "$version_dir/historical-release-provenance.json"

jq '.assets[0].digest = "sha256:0000000000000000000000000000000000000000000000000000000000000000"' \
  "$temporary/provenance" >"$version_dir/historical-release-provenance.json"
expect_rejected wrong-digest
cp "$temporary/provenance" "$version_dir/historical-release-provenance.json"

jq '.source_tag = "candy-core-v0.3.6"' \
  "$temporary/provenance" >"$version_dir/historical-release-provenance.json"
expect_rejected wrong-source-tag
cp "$temporary/provenance" "$version_dir/historical-release-provenance.json"

jq '.assets += [.assets[0]]' \
  "$temporary/provenance" >"$version_dir/historical-release-provenance.json"
expect_rejected duplicate-asset
cp "$temporary/provenance" "$version_dir/historical-release-provenance.json"

printf '%064d  missing\n' 0 >>"$version_dir/SHA256SUMS"
expect_rejected bad-checksum-index
(
  cd "$version_dir"
  sha256sum candy-core-0.3.5-linux-amd64 >SHA256SUMS
)

rm "$version_dir/historical-release-provenance.json"
expect_rejected missing-provenance

printf '%s\n' 'Historical Meta Core mirror verifier tests passed'
