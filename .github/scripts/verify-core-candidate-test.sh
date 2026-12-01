#!/usr/bin/env bash

set -euo pipefail

root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
verifier=$root/.github/scripts/verify-core-candidate.sh
temporary=$(mktemp -d "${TMPDIR:-/tmp}/candy-core-candidate-verify.XXXXXX")
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

candidate=$temporary/candidate
records=$temporary/records
mkdir -p "$candidate"
mkdir -p "$records"
version=0.3.70
commit=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
tag="candidate-core-v$version-${commit:0:12}"

record_artifact() {
  local path=$1 component=$2 target=$3 role=$4
  jq -nc --arg name "$(basename "$path")" --arg component "$component" \
    --arg target "$target" --arg role "$role" \
    --arg sha256 "$(sha256sum "$path" | awk '{print $1}')" \
    --argjson size_bytes "$(wc -c < "$path" | tr -d ' ')" '
      {name:$name,component:$component,target:$target,sha256:$sha256,size_bytes:$size_bytes}
      + (if $role == "" then {} else {role:$role} end)
    ' > "$records/$(basename "$path").json"
}

target_lines="$temporary/targets.jsonl"
cloud_lines="$temporary/cloud.jsonl"
: > "$target_lines"
: > "$cloud_lines"
artifact_lines="$temporary/artifacts.jsonl"
: > "$artifact_lines"

for target in x86_64-unknown-linux-musl armv7-unknown-linux-musleabihf aarch64-unknown-linux-musl; do
  case "$target" in
    x86_64-unknown-linux-musl) arch=x86_64 ;;
    armv7-unknown-linux-musleabihf) arch=armv7 ;;
    aarch64-unknown-linux-musl) arch=aarch64 ;;
  esac
  base="candy-core-$version-$target"
  printf '%s\n' "$base bundle" > "$candidate/$base.tar.gz"
  printf '%s\n' "$base checksum" > "$candidate/$base.tar.gz.sha256"
  printf '%s\n' "$base manifest" > "$candidate/$base.manifest.json"
  for component in bundle checksum manifest; do
    case "$component" in
      bundle) path="$candidate/$base.tar.gz"; kind=core-bundle ;;
      checksum) path="$candidate/$base.tar.gz.sha256"; kind=bundle-checksum ;;
      manifest) path="$candidate/$base.manifest.json"; kind=core-manifest ;;
    esac
    record_artifact "$path" "$kind" "$target" ""
    cat "$records/$(basename "$path").json" >> "$artifact_lines"
  done
  jq -s --arg target "$target" --arg arch "$arch" '
    {rust_target:$target,os:"linux",architecture:$arch,libc:"musl",artifacts:.}
  ' "$records/$base.tar.gz.json" "$records/$base.tar.gz.sha256.json" "$records/$base.manifest.json.json" >> "$target_lines"
done

for target in x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu; do
  case "$target" in
    x86_64-unknown-linux-gnu) arch=x86_64 ;;
    aarch64-unknown-linux-gnu) arch=aarch64 ;;
  esac
  base="candy-core-$version-cloud-abi-$target"
  printf '%s\n' "$base bundle" > "$candidate/$base.tar.gz"
  printf '%s\n' "$base checksum" > "$candidate/$base.tar.gz.sha256"
  printf '%s\n' "$base manifest" > "$candidate/$base.manifest.json"
  for component in bundle checksum manifest; do
    case "$component" in
      bundle) path="$candidate/$base.tar.gz"; kind=cloud-abi-bundle ;;
      checksum) path="$candidate/$base.tar.gz.sha256"; kind=bundle-checksum ;;
      manifest) path="$candidate/$base.manifest.json"; kind=cloud-abi-manifest ;;
    esac
    record_artifact "$path" "$kind" "$target" cloud-abi
    cat "$records/$(basename "$path").json" >> "$artifact_lines"
  done
  jq -s --arg target "$target" --arg arch "$arch" '
    {rust_target:$target,os:"linux",architecture:$arch,libc:"glibc",role:"cloud-abi",artifacts:.}
  ' "$records/$base.tar.gz.json" "$records/$base.tar.gz.sha256.json" "$records/$base.manifest.json.json" >> "$cloud_lines"
done

targets=$(jq -s . "$target_lines")
cloud=$(jq -s . "$cloud_lines")
artifacts=$(jq -s . "$artifact_lines")
jq -n \
  --arg commit "$commit" --arg version "$version" \
  --argjson targets "$targets" --argjson cloud "$cloud" --argjson artifacts "$artifacts" '
  {schema_version:4,release_kind:"candy-core-unsigned-candidate",
   source:{repository:"reTsubasa/candy-core",commit:$commit},
   core:{version:$version},unsigned:true,
   appearance_profiles:[
     {id:"native-v1",version:1,carrier:"udp",alpn:"candy/0.3",digest:"c997b7a253e7a2a091dd70307401647a60967d976ce6479092ab11ded6205500"},
     {id:"native-v1",version:1,carrier:"tcp",alpn:"candy-tcp/3",digest:"8c08a734bc09196e9953a291f61ef7bb004a5e2f5a9e0043eeefe6f59cab3dca"},
     {id:"native-v1",version:1,carrier:"auto",alpn:"candy/0.3",digest:"0954d5d30ec5c41c0b44383b3c6ff903fe59785fc4a23df44c549a701803fa0f"}
   ],
   internal_appearance_profiles:[
     {id:"tcp-h2-v1",version:1,carrier:"tcp",alpn:"h2",
      digest:"8065837274a2d239a2c91f5d35495cf808dae2864e48f86b6a21f1cb05251d66",
      capabilities:{authentication:["psk","cloud_grant_v1"],carriers:["tcp"],protocols:["h2"],udp_over_h2:false}}
   ],
   targets:$targets,cloud_abi:$cloud,artifacts:$artifacts}
' > "$candidate/core-candidate-metadata.json"

"$verifier" "$tag" "$candidate" >/dev/null

printf '%s\n' extra > "$candidate/unexpected"
if "$verifier" "$tag" "$candidate" >"$temporary/extra.out" 2>&1; then
  printf '%s\n' "extra candidate asset was accepted" >&2
  exit 1
fi
rm "$candidate/unexpected"

printf '%s\n' tampered >> "$candidate/candy-core-$version-x86_64-unknown-linux-musl.tar.gz"
if "$verifier" "$tag" "$candidate" >"$temporary/tampered.out" 2>&1; then
  printf '%s\n' "tampered candidate asset was accepted" >&2
  exit 1
fi

if "$verifier" "candidate-core-v$version-ffffffffffff" "$candidate" >"$temporary/tag.out" 2>&1; then
  printf '%s\n' "mismatched candidate tag was accepted" >&2
  exit 1
fi

printf '%s\n' "Core candidate verifier tests passed"
