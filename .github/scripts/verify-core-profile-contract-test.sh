#!/bin/sh

set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
verifier=$root/.github/scripts/verify-core-profile-contract.sh
temporary=$(mktemp -d "${TMPDIR:-/tmp}/candy-core-profile-contract.XXXXXX")
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

jq -n '{
  appearance_profiles: [
    {id:"native-v1",version:1,carrier:"udp",alpn:"candy/0.3",digest:"c997b7a253e7a2a091dd70307401647a60967d976ce6479092ab11ded6205500"},
    {id:"native-v1",version:1,carrier:"tcp",alpn:"candy-tcp/3",digest:"8c08a734bc09196e9953a291f61ef7bb004a5e2f5a9e0043eeefe6f59cab3dca"},
    {id:"native-v1",version:1,carrier:"auto",alpn:"candy/0.3",digest:"0954d5d30ec5c41c0b44383b3c6ff903fe59785fc4a23df44c549a701803fa0f"}
  ],
  internal_appearance_profiles: [
    {id:"tcp-h2-v1",version:1,carrier:"tcp",alpn:"h2",digest:"8065837274a2d239a2c91f5d35495cf808dae2864e48f86b6a21f1cb05251d66",capabilities:{carriers:["tcp"],protocols:["h2"],authentication:["psk","cloud_grant_v1"],udp_over_h2:false}}
  ]
}' > "$temporary/valid.json"

"$verifier" full "$temporary/valid.json"
if "$verifier" native-only "$temporary/valid.json" >"$temporary/native-full.out" 2>&1; then
  printf 'native-only profile contract accepted internal profiles\n' >&2
  exit 1
fi
jq 'del(.internal_appearance_profiles)' "$temporary/valid.json" > "$temporary/valid-native.json"
"$verifier" native-only "$temporary/valid-native.json"
if "$verifier" full "$temporary/valid-native.json" >"$temporary/full-native.out" 2>&1; then
  printf 'full profile contract accepted missing internal profiles\n' >&2
  exit 1
fi

expect_rejected() {
  label=$1
  filter=$2
  jq "$filter" "$temporary/valid.json" > "$temporary/$label.json"
  if "$verifier" full "$temporary/$label.json" >"$temporary/$label.out" 2>&1; then
    printf 'invalid Core profile contract was accepted: %s\n' "$label" >&2
    exit 1
  fi
}

if "$verifier" bogus "$temporary/valid.json" >"$temporary/bogus-mode.out" 2>&1; then
  printf 'unknown profile contract mode was accepted\n' >&2
  exit 1
fi
expect_rejected missing-internal 'del(.internal_appearance_profiles)'
expect_rejected public-fourth-profile \
  '.appearance_profiles += [{id:"native-v1",version:1,carrier:"tcp",alpn:"h2",digest:"8065837274a2d239a2c91f5d35495cf808dae2864e48f86b6a21f1cb05251d66"}]'
expect_rejected unknown-internal '.internal_appearance_profiles[0].id = "tcp-h2-v2"'
expect_rejected wrong-version '.internal_appearance_profiles[0].version = 2'
expect_rejected wrong-carrier '.internal_appearance_profiles[0].carrier = "auto"'
expect_rejected wrong-alpn '.internal_appearance_profiles[0].alpn = "candy-tcp/3"'
expect_rejected wrong-digest \
  '.internal_appearance_profiles[0].digest = "0000000000000000000000000000000000000000000000000000000000000000"'
expect_rejected uppercase-digest \
  '.internal_appearance_profiles[0].digest = "8065837274A2D239A2C91F5D35495CF808DAE2864E48F86B6A21F1CB05251D66"'
expect_rejected missing-capabilities 'del(.internal_appearance_profiles[0].capabilities)'
expect_rejected extra-capability '.internal_appearance_profiles[0].capabilities.quic = true'
expect_rejected undeclared-tcp '.internal_appearance_profiles[0].capabilities.carriers = ["udp"]'
expect_rejected undeclared-h2 '.internal_appearance_profiles[0].capabilities.protocols = ["h3"]'
expect_rejected undeclared-cloud-grant \
  '.internal_appearance_profiles[0].capabilities.authentication = ["psk"]'
expect_rejected udp-over-h2 '.internal_appearance_profiles[0].capabilities.udp_over_h2 = true'
expect_rejected stringly-udp-over-h2 \
  '.internal_appearance_profiles[0].capabilities.udp_over_h2 = "false"'
expect_rejected duplicate-internal \
  '.internal_appearance_profiles += [.internal_appearance_profiles[0]]'
expect_rejected native-extra-field '.appearance_profiles[0].capabilities = {}'

printf '%s\n' 'Core profile contract verifier tests passed'
