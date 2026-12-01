#!/bin/sh

set -eu

mode=${1:?profile contract mode is required}
file=${2:?profile contract JSON is required}

fail() {
  printf '%s\n' "verify-core-profile-contract: $*" >&2
  exit 1
}

case "$mode" in
  native-only) full=false ;;
  full) full=true ;;
  *) fail "profile contract mode must be native-only or full" ;;
esac

[ -f "$file" ] && [ ! -L "$file" ] || fail "profile contract is not a regular file"

jq -e --argjson full "$full" '
  def digest:
    type == "string" and test("^[0-9a-f]{64}$");

  def native_profile:
    (keys | sort) == ["alpn", "carrier", "digest", "id", "version"] and
    .id == "native-v1" and
    .version == 1 and
    (.digest | digest) and
    ((.carrier == "udp" and .alpn == "candy/0.3" and
      .digest == "c997b7a253e7a2a091dd70307401647a60967d976ce6479092ab11ded6205500") or
     (.carrier == "tcp" and .alpn == "candy-tcp/3" and
      .digest == "8c08a734bc09196e9953a291f61ef7bb004a5e2f5a9e0043eeefe6f59cab3dca") or
     (.carrier == "auto" and .alpn == "candy/0.3" and
      .digest == "0954d5d30ec5c41c0b44383b3c6ff903fe59785fc4a23df44c549a701803fa0f"));

  def tcp_h2_profile:
    (keys | sort) == ["alpn", "capabilities", "carrier", "digest", "id", "version"] and
    .id == "tcp-h2-v1" and
    .version == 1 and
    .carrier == "tcp" and
    .alpn == "h2" and
    .digest == "8065837274a2d239a2c91f5d35495cf808dae2864e48f86b6a21f1cb05251d66" and
    (.capabilities | type) == "object" and
    (.capabilities | keys | sort) ==
      ["authentication", "carriers", "protocols", "udp_over_h2"] and
    .capabilities.carriers == ["tcp"] and
    .capabilities.protocols == ["h2"] and
    .capabilities.authentication == ["psk", "cloud_grant_v1"] and
    .capabilities.udp_over_h2 == false;

  (.appearance_profiles | type) == "array" and
  (.appearance_profiles | length) == 3 and
  ([.appearance_profiles[].carrier] | sort) == ["auto", "tcp", "udp"] and
  ([.appearance_profiles[].carrier] | unique | length) == 3 and
  all(.appearance_profiles[]; native_profile) and
  (if $full then
     (.internal_appearance_profiles | type) == "array" and
     (.internal_appearance_profiles | length) == 1 and
     (.internal_appearance_profiles[0] | tcp_h2_profile)
   else
     .internal_appearance_profiles == null
   end)
' "$file" >/dev/null || fail "profile contract mismatch"
