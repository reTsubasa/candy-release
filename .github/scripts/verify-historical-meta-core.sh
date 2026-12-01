#!/bin/sh

set -eu

fail() {
  printf '%s\n' "verify-historical-meta-core: $*" >&2
  exit 1
}

[ "$#" -le 1 ] || fail "usage: $0 [HISTORY_ROOT]"

root=${1:-history/meta-core}
[ -d "$root" ] && [ ! -L "$root" ] || fail "history root is not a directory"

for command in awk basename cmp find grep jq sha256sum sort tr wc; do
  command -v "$command" >/dev/null 2>&1 || fail "required command is missing: $command"
done

temporary=$(mktemp -d "${TMPDIR:-/tmp}/candy-history-meta-core.XXXXXX")
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

file_size() {
  wc -c < "$1" | tr -d ' '
}

file_sha() {
  sha256sum "$1" | awk '{ print tolower($1) }'
}

[ -z "$(find "$root" -mindepth 1 -maxdepth 1 ! -type d -print -quit)" ] ||
  fail "history root contains a non-directory entry"

find "$root" -mindepth 1 -maxdepth 1 -type d -print | sort >"$temporary/versions"
[ -s "$temporary/versions" ] || fail "history root contains no version directories"

while IFS= read -r directory; do
  version=${directory##*/}
  printf '%s' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' ||
    fail "invalid historical version directory: $version"

  provenance="$directory/historical-release-provenance.json"
  [ -f "$provenance" ] && [ ! -L "$provenance" ] ||
    fail "historical provenance is missing: $version"
  [ -z "$(find "$directory" -mindepth 1 -maxdepth 1 ! -type f -print -quit)" ] ||
    fail "historical mirror contains a non-file entry: $version"

  jq -e --arg version "$version" '
    . as $document |
    (keys | sort) == [
      "assets",
      "kind",
      "schema_version",
      "source_prerelease",
      "source_repository",
      "source_tag",
      "source_target_commitish"
    ] and
    .schema_version == 1 and
    .kind == "historical-meta-core-mirror" and
    .source_repository == "reTsubasa/candy-meta-core" and
    ((.source_tag == ("candy-core-" + $version)) or
     (.source_tag == ("candy-core-v" + $version))) and
    (.source_target_commitish | type == "string" and length > 0 and length <= 256 and
      test("^[A-Za-z0-9._/-]+$")) and
    (.source_prerelease | type == "boolean") and
    (.assets | type == "array" and length > 0 and length <= 32) and
    ([.assets[].name] | unique | length) == (.assets | length) and
    all(.assets[];
      (keys | sort) == ["digest", "name", "size", "source_url"] and
      (.name | type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]*$")) and
      (.size | type == "number" and floor == . and . > 0) and
      (.digest | type == "string" and test("^sha256:[0-9a-f]{64}$")) and
      (.source_url ==
        ("https://github.com/reTsubasa/candy-meta-core/releases/download/" +
         $document.source_tag + "/" + .name)))
  ' "$provenance" >/dev/null || fail "historical provenance is invalid: $version"

  printf '%s\n' 'historical-release-provenance.json' >"$temporary/expected-assets"
  jq -r '.assets[].name' "$provenance" >>"$temporary/expected-assets"
  sort -o "$temporary/expected-assets" "$temporary/expected-assets"
  find "$directory" -mindepth 1 -maxdepth 1 -type f -exec basename {} \; |
    sort >"$temporary/actual-assets"
  cmp "$temporary/expected-assets" "$temporary/actual-assets" >/dev/null ||
    fail "historical asset set differs from provenance: $version"

  jq -r '.assets[] | [.name, .size, .digest] | @tsv' "$provenance" >"$temporary/assets"
  tab=$(printf '\t')
  while IFS="$tab" read -r name expected_size digest; do
    path="$directory/$name"
    [ -f "$path" ] && [ ! -L "$path" ] ||
      fail "historical asset is missing or not a regular file: $version/$name"
    [ "$(file_size "$path")" = "$expected_size" ] ||
      fail "historical asset size mismatch: $version/$name"
    [ "$(file_sha "$path")" = "${digest#sha256:}" ] ||
      fail "historical asset SHA-256 mismatch: $version/$name"
  done <"$temporary/assets"

  checksums="$directory/SHA256SUMS"
  if [ -e "$checksums" ] || [ -L "$checksums" ]; then
    [ -f "$checksums" ] && [ ! -L "$checksums" ] ||
      fail "historical SHA256SUMS is not a regular file: $version"
    jq -e --arg name SHA256SUMS \
      'any(.assets[]; .name == $name)' "$provenance" >/dev/null ||
      fail "historical SHA256SUMS is not covered by provenance: $version"
    awk '
      NF {
        if (NF != 2 || length($1) != 64 || $1 ~ /[^0-9a-f]/) exit 1
        seen[$2] += 1
        if (seen[$2] != 1) exit 1
        count += 1
      }
      END { exit (count > 0) ? 0 : 1 }
    ' "$checksums" || fail "historical SHA256SUMS is malformed: $version"
    while read -r digest name; do
      jq -e --arg name "$name" \
        'any(.assets[]; .name == $name)' "$provenance" >/dev/null ||
        fail "historical SHA256SUMS references an unlisted asset: $version/$name"
      [ -f "$directory/$name" ] && [ ! -L "$directory/$name" ] ||
        fail "historical SHA256SUMS references a missing asset: $version/$name"
      [ "$(file_sha "$directory/$name")" = "$digest" ] ||
        fail "historical SHA256SUMS mismatch: $version/$name"
    done <"$checksums"
  fi
done <"$temporary/versions"

printf '%s\n' "verified historical Meta Core mirror: $root"
