#!/bin/sh

set -eu

fail() {
  printf '%s\n' "core-profile-mode: $*" >&2
  exit 1
}

[ "$#" -eq 1 ] || fail "usage: $0 CORE_RELEASE_METADATA"

metadata=$1
[ -f "$metadata" ] && [ ! -L "$metadata" ] || fail "Core release metadata is not a regular file"

script_dir=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
profile_verifier="$script_dir/verify-core-profile-contract.sh"
schema=$(jq -er '.schema_version' "$metadata") || fail "Core release metadata schema version is missing"

case "$schema" in
  2)
    appearance_present=$(jq -r 'has("appearance_profiles") and (.appearance_profiles != null)' "$metadata")
    internal_present=$(jq -r 'has("internal_appearance_profiles") and (.internal_appearance_profiles != null)' "$metadata")
    case "$appearance_present:$internal_present" in
      false:false)
        printf '%s\n' none
        ;;
      true:false)
        "$profile_verifier" native-only "$metadata" || fail "native profile contract mismatch"
        printf '%s\n' native-only
        ;;
      *)
        fail "schema version 2 profile fields are inconsistent"
        ;;
    esac
    ;;
  3)
    "$profile_verifier" full "$metadata" || fail "full profile contract mismatch"
    printf '%s\n' full
    ;;
  *)
    fail "unsupported Core release metadata schema version: $schema"
    ;;
esac
