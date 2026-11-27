#!/bin/sh

set -eu

version=${1:?Core version is required}
metadata=${2:?Core release metadata is required}
shift 2
[ "$#" -gt 0 ] || { printf '%s\n' 'Signed Core manifest is required' >&2; exit 1; }

for manifest in "$@"; do
manifest_version=$(jq -er '.core.core_version' "$manifest")
[ "$manifest_version" = "$version" ] || exit 1
process_api=$(jq -er '.process_api_version' "$manifest")
core_api=$(jq -er '.core.core_api_version' "$manifest")
protocol=$(jq -er '.core.protocol_version | "\(.major).\(.minor)"' "$manifest")

temporary=$(mktemp -d "${TMPDIR:-/tmp}/candy-core-profile-verify.XXXXXX")
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

# Profiles are part of the signed Core manifest.  Compare canonical JSON rather
# than trusting the release metadata copy, so a metadata-only profile change
# cannot advertise capabilities that the signed executable does not contain.
jq -S -e '.appearance_profiles' "$manifest" >"$temporary/manifest-profiles.json"
jq -S -e '.appearance_profiles' "$metadata" >"$temporary/metadata-profiles.json"
cmp "$temporary/manifest-profiles.json" "$temporary/metadata-profiles.json" >/dev/null || {
  echo "release metadata appearance profiles differ from signed Core manifest" >&2
  exit 1
}
manifest_profiles=$(jq -cS -er '.appearance_profiles' "$manifest")

jq -e --arg version "$version" \
  --argjson process_api "$process_api" \
  --argjson core_api "$core_api" \
  --arg protocol "$protocol" \
  --argjson manifest_profiles "$manifest_profiles" '
    .core.version == $version and
    .core.process_api_version == $process_api and
    .core.core_api_version == $core_api and
    .core.protocol_version == $protocol and
    (.appearance_profiles | type) == "array" and
    (.appearance_profiles | sort_by(.carrier)) == ($manifest_profiles | sort_by(.carrier)) and
    (.appearance_profiles | length) == 3 and
    ([.appearance_profiles[].carrier] | sort) == ["auto","tcp","udp"] and
    all(.appearance_profiles[];
      .id == "native-v1" and .version == 1 and
      ((.carrier == "udp" and .alpn == "candy/0.3" and .digest == "c997b7a253e7a2a091dd70307401647a60967d976ce6479092ab11ded6205500") or
       (.carrier == "tcp" and .alpn == "candy-tcp/3" and .digest == "8c08a734bc09196e9953a291f61ef7bb004a5e2f5a9e0043eeefe6f59cab3dca") or
       (.carrier == "auto" and .alpn == "candy/0.3" and .digest == "0954d5d30ec5c41c0b44383b3c6ff903fe59785fc4a23df44c549a701803fa0f")))
  ' "$metadata" >/dev/null
done
