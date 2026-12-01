#!/bin/sh

set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
verifier=$root/.github/scripts/verify-core-release-metadata.sh
mode_verifier=$root/.github/scripts/core-profile-mode.sh
temporary=$(mktemp -d "${TMPDIR:-/tmp}/candy-core-metadata.XXXXXX")
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

jq -n '{
  schema_version: 3,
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
  ],
  internal_appearance_profiles: [
    {id:"tcp-h2-v1",version:1,carrier:"tcp",alpn:"h2",digest:"8065837274a2d239a2c91f5d35495cf808dae2864e48f86b6a21f1cb05251d66",capabilities:{carriers:["tcp"],protocols:["h2"],authentication:["psk","cloud_grant_v1"],udp_over_h2:false}}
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
  ],
  internal_appearance_profiles: [
    {id:"tcp-h2-v1",version:1,carrier:"tcp",alpn:"h2",digest:"8065837274a2d239a2c91f5d35495cf808dae2864e48f86b6a21f1cb05251d66",capabilities:{carriers:["tcp"],protocols:["h2"],authentication:["psk","cloud_grant_v1"],udp_over_h2:false}}
  ]
}' > "$temporary/manifest.json"

"$verifier" 0.3.14 "$temporary/metadata.json" "$temporary/manifest.json"

expect_mode() {
  mode=$("$mode_verifier" "$1")
  [ "$mode" = "$2" ] || {
    printf 'expected profile mode %s, got %s\n' "$2" "$mode" >&2
    exit 1
  }
}

expect_mode "$temporary/metadata.json" full

expect_rejected() {
  label=$1
  shift
  if "$@" >"$temporary/rejected.out" 2>&1; then
    printf 'invalid Core release metadata was accepted: %s\n' "$label" >&2
    exit 1
  fi
}

# Metadata from 0.3.69 has schema 2 with only the native profiles.
jq 'del(.internal_appearance_profiles) | .schema_version = 2 | .core.version = "0.3.69"' \
  "$temporary/metadata.json" > "$temporary/native-0.3.69-metadata.json"
jq 'del(.internal_appearance_profiles) | .core.core_version = "0.3.69"' \
  "$temporary/manifest.json" > "$temporary/native-0.3.69-manifest.json"
"$verifier" 0.3.69 "$temporary/native-0.3.69-metadata.json" "$temporary/native-0.3.69-manifest.json"
expect_mode "$temporary/native-0.3.69-metadata.json" native-only

# Metadata from 0.3.68 has schema 2 and no profile fields.
jq 'del(.appearance_profiles, .internal_appearance_profiles) | .schema_version = 2 | .core.version = "0.3.68"' \
  "$temporary/metadata.json" > "$temporary/none-0.3.68-metadata.json"
jq 'del(.appearance_profiles, .internal_appearance_profiles) | .core.core_version = "0.3.68"' \
  "$temporary/manifest.json" > "$temporary/none-0.3.68-manifest.json"
"$verifier" 0.3.68 "$temporary/none-0.3.68-metadata.json" "$temporary/none-0.3.68-manifest.json"
expect_mode "$temporary/none-0.3.68-metadata.json" none

jq '.schema_version = 4' \
  "$temporary/metadata.json" > "$temporary/unsupported-schema.json"
expect_rejected unsupported-schema \
  "$mode_verifier" "$temporary/unsupported-schema.json"

jq '.schema_version = 2 | del(.appearance_profiles)' \
  "$temporary/metadata.json" > "$temporary/internal-only-metadata.json"
expect_rejected internal-only-schema2 \
  "$mode_verifier" "$temporary/internal-only-metadata.json"

jq '.schema_version = 2 | .core.version = "0.3.69"' \
  "$temporary/metadata.json" > "$temporary/schema2-with-internal-metadata.json"
jq '.core.version = "0.3.69"' \
  "$temporary/metadata.json" > "$temporary/full-0.3.69-metadata.json"
jq '.core.core_version = "0.3.69"' \
  "$temporary/manifest.json" > "$temporary/full-0.3.69-manifest.json"
jq 'del(.internal_appearance_profiles) | .core.core_version = "0.3.68"' \
  "$temporary/manifest.json" > "$temporary/native-0.3.68-manifest.json"
expect_rejected schema2-with-internal \
  "$verifier" 0.3.69 "$temporary/schema2-with-internal-metadata.json" "$temporary/full-0.3.69-manifest.json"
expect_rejected full-schema-with-native-manifest \
  "$verifier" 0.3.69 "$temporary/full-0.3.69-metadata.json" "$temporary/native-0.3.69-manifest.json"
expect_rejected none-metadata-with-native-manifest \
  "$verifier" 0.3.68 "$temporary/none-0.3.68-metadata.json" "$temporary/native-0.3.68-manifest.json"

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

jq 'del(.internal_appearance_profiles)' \
  "$temporary/metadata.json" > "$temporary/missing-internal-profile.json"
expect_rejected missing-internal-profile \
  "$verifier" 0.3.14 "$temporary/missing-internal-profile.json" "$temporary/manifest.json"

jq '.internal_appearance_profiles[0].digest = "0000000000000000000000000000000000000000000000000000000000000000"' \
  "$temporary/metadata.json" > "$temporary/wrong-internal-digest.json"
expect_rejected wrong-internal-digest \
  "$verifier" 0.3.14 "$temporary/wrong-internal-digest.json" "$temporary/manifest.json"

jq 'del(.internal_appearance_profiles[0].capabilities)' \
  "$temporary/metadata.json" > "$temporary/missing-internal-capabilities.json"
expect_rejected missing-internal-capabilities \
  "$verifier" 0.3.14 "$temporary/missing-internal-capabilities.json" "$temporary/manifest.json"

jq '.internal_appearance_profiles[0].capabilities.udp_over_h2 = true' \
  "$temporary/metadata.json" > "$temporary/illegal-internal-capabilities.json"
expect_rejected illegal-internal-capabilities \
  "$verifier" 0.3.14 "$temporary/illegal-internal-capabilities.json" "$temporary/manifest.json"

jq '.internal_appearance_profiles[0].id = "tcp-h2-v2"' \
  "$temporary/manifest.json" > "$temporary/manifest-unknown-internal-profile.json"
expect_rejected unknown-internal-profile \
  "$verifier" 0.3.14 "$temporary/metadata.json" "$temporary/manifest-unknown-internal-profile.json"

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
