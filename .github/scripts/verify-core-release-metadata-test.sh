#!/bin/sh

set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
verifier=$root/.github/scripts/verify-core-release-metadata.sh
temporary=$(mktemp -d "${TMPDIR:-/tmp}/candy-core-metadata.XXXXXX")
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

jq -n '{
  schema_version: 2,
  core: {
    version: "0.3.14",
    core_api_version: 1,
    process_api_version: 1,
    protocol_version: "0.3"
  },
  appearance_profiles: [
    {id:"native-v1",version:1,carrier:"udp",alpn:"candy/0.3",digest:"c997b7a253e7a2a091dd70307401647a60967d976ce6479092ab11ded6205500"},
    {id:"native-v1",version:1,carrier:"tcp",alpn:"candy-tcp/3",digest:"8c08a734bc09196e9953a291f61ef7bb004a5e2f5a9e0043eeefe6f59cab3dca"},
    {id:"native-v1",version:1,carrier:"auto",alpn:"candy/0.3",digest:"0954d5d30ec5c41c0b44383b3c6ff903fe59785fc4a23df44c549a701803fa0f"}
  ]
}' > "$temporary/metadata.json"

jq -n '{
  schema_version: 1,
  process_api_version: 1,
  core: {
    core_version: "0.3.14",
    core_api_version: 1,
    process_api_version: 1,
    protocol_version: {major: 0, minor: 3}
  },
  appearance_profiles: [
    {id:"native-v1",version:1,carrier:"udp",alpn:"candy/0.3",digest:"c997b7a253e7a2a091dd70307401647a60967d976ce6479092ab11ded6205500"},
    {id:"native-v1",version:1,carrier:"tcp",alpn:"candy-tcp/3",digest:"8c08a734bc09196e9953a291f61ef7bb004a5e2f5a9e0043eeefe6f59cab3dca"},
    {id:"native-v1",version:1,carrier:"auto",alpn:"candy/0.3",digest:"0954d5d30ec5c41c0b44383b3c6ff903fe59785fc4a23df44c549a701803fa0f"}
  ]
}' > "$temporary/manifest.json"

"$verifier" 0.3.14 "$temporary/metadata.json" "$temporary/manifest.json"

expect_rejected() {
  label=$1
  shift
  if "$@" >"$temporary/rejected.out" 2>&1; then
    printf 'invalid Core release metadata was accepted: %s\n' "$label" >&2
    exit 1
  fi
}

jq '.core.version as $version | del(.core.version) | .core.core_version = $version' \
  "$temporary/metadata.json" > "$temporary/legacy-field.json"
expect_rejected legacy-version-field \
  "$verifier" 0.3.14 "$temporary/legacy-field.json" "$temporary/manifest.json"

jq '.core.protocol_version = "0.4"' \
  "$temporary/metadata.json" > "$temporary/wrong-protocol.json"
expect_rejected wrong-protocol \
  "$verifier" 0.3.14 "$temporary/wrong-protocol.json" "$temporary/manifest.json"

jq '.core.process_api_version = 2' \
  "$temporary/metadata.json" > "$temporary/wrong-process-api.json"
expect_rejected wrong-process-api \
  "$verifier" 0.3.14 "$temporary/wrong-process-api.json" "$temporary/manifest.json"

jq '(.appearance_profiles[] | select(.carrier == "tcp") | .digest) = "0000000000000000000000000000000000000000000000000000000000000000"' \
  "$temporary/metadata.json" > "$temporary/wrong-appearance-digest.json"
expect_rejected wrong-appearance-digest \
  "$verifier" 0.3.14 "$temporary/wrong-appearance-digest.json" "$temporary/manifest.json"

jq '(.appearance_profiles[] | select(.carrier == "udp") | .alpn) = "h3"' \
  "$temporary/metadata.json" > "$temporary/wrong-appearance-alpn.json"
expect_rejected wrong-appearance-alpn \
  "$verifier" 0.3.14 "$temporary/wrong-appearance-alpn.json" "$temporary/manifest.json"

jq '(.appearance_profiles[] | select(.carrier == "tcp") | .digest) = "0000000000000000000000000000000000000000000000000000000000000000"' \
  "$temporary/manifest.json" > "$temporary/manifest-profile-mismatch.json"
expect_rejected signed-manifest-profile-mismatch \
  "$verifier" 0.3.14 "$temporary/metadata.json" "$temporary/manifest-profile-mismatch.json"

"$verifier" 0.3.14 "$temporary/metadata.json" \
  "$temporary/manifest.json" "$temporary/manifest.json" "$temporary/manifest.json"

expect_rejected second-target-profile-mismatch \
  "$verifier" 0.3.14 "$temporary/metadata.json" \
  "$temporary/manifest.json" "$temporary/manifest-profile-mismatch.json" "$temporary/manifest.json"
expect_rejected third-target-profile-mismatch \
  "$verifier" 0.3.14 "$temporary/metadata.json" \
  "$temporary/manifest.json" "$temporary/manifest.json" "$temporary/manifest-profile-mismatch.json"

jq '.core.core_version = "0.3.13"' \
  "$temporary/manifest.json" > "$temporary/manifest-wrong-version.json"
expect_rejected target-version-mismatch \
  "$verifier" 0.3.14 "$temporary/metadata.json" \
  "$temporary/manifest.json" "$temporary/manifest-wrong-version.json"

printf '%s\n' 'Core release metadata verifier tests passed'
