#!/bin/sh

set -eu

fail() {
  printf '%s\n' "verify-core-release-metadata: $*" >&2
  exit 1
}

version=${1:?Core version is required}
metadata=${2:?Core release metadata is required}
shift 2
[ "$#" -gt 0 ] || fail "signed Core manifest is required"

script_dir=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
profile_verifier="$script_dir/verify-core-profile-contract.sh"
metadata_schema=$(jq -er '.schema_version' "$metadata") || fail "release metadata schema version is missing"

case "$metadata_schema" in
  2)
    if jq -e 'has("appearance_profiles") and (.appearance_profiles != null)' "$metadata" >/dev/null; then
      profile_mode=native-only
      "$profile_verifier" "$profile_mode" "$metadata" ||
        fail "legacy native profile contract mismatch"
    else
      profile_mode=none
      jq -e '(.appearance_profiles == null) and (.internal_appearance_profiles == null)' \
        "$metadata" >/dev/null ||
        fail "legacy release metadata has unexpected profile fields"
    fi
    ;;
  3)
    profile_mode=full
    "$profile_verifier" "$profile_mode" "$metadata" ||
      fail "release profile contract mismatch"
    ;;
  *)
    fail "unsupported release metadata schema version: $metadata_schema"
    ;;
esac

temporary=$(mktemp -d "${TMPDIR:-/tmp}/candy-core-profile-verify.XXXXXX")
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

for manifest in "$@"; do
  manifest_version=$(jq -er '.core.core_version' "$manifest") ||
    fail "signed manifest version is missing"
  [ "$manifest_version" = "$version" ] || fail "signed manifest version mismatch"
  process_api=$(jq -er '.process_api_version' "$manifest")
  core_api=$(jq -er '.core.core_api_version' "$manifest")
  protocol=$(jq -er '.core.protocol_version | "\(.major).\(.minor)"' "$manifest")

  case "$profile_mode" in
    full)
      "$profile_verifier" full "$manifest" ||
        fail "signed manifest profile contract mismatch"
      ;;
    native-only)
      "$profile_verifier" native-only "$manifest" ||
        fail "signed manifest native profile contract mismatch"
      ;;
    none)
      jq -e '(.appearance_profiles == null) and (.internal_appearance_profiles == null)' \
        "$manifest" >/dev/null ||
        fail "legacy signed manifest has unexpected profile fields"
      ;;
  esac

  # Profiles are part of the signed Core manifest. Compare canonical JSON rather
  # than trusting the release metadata copy, so a metadata-only profile change
  # cannot advertise capabilities that the signed executable does not contain.
  if [ "$profile_mode" = full ] || [ "$profile_mode" = native-only ]; then
    jq -S -e '.appearance_profiles' "$manifest" >"$temporary/manifest-profiles.json"
    jq -S -e '.appearance_profiles' "$metadata" >"$temporary/metadata-profiles.json"
    cmp "$temporary/manifest-profiles.json" "$temporary/metadata-profiles.json" >/dev/null ||
      fail "release metadata appearance profiles differ from signed Core manifest"
  fi
  if [ "$profile_mode" = full ]; then
    jq -S -e '.internal_appearance_profiles' "$manifest" >"$temporary/manifest-internal-profiles.json"
    jq -S -e '.internal_appearance_profiles' "$metadata" >"$temporary/metadata-internal-profiles.json"
    cmp "$temporary/manifest-internal-profiles.json" "$temporary/metadata-internal-profiles.json" >/dev/null ||
      fail "release metadata internal appearance profiles differ from signed Core manifest"
  fi

  jq -e --arg version "$version" \
    --argjson process_api "$process_api" \
    --argjson core_api "$core_api" \
    --arg protocol "$protocol" '
      .core.version == $version and
      .core.process_api_version == $process_api and
      .core.core_api_version == $core_api and
      .core.protocol_version == $protocol
    ' "$metadata" >/dev/null || fail "release metadata API/protocol mismatch"
done
