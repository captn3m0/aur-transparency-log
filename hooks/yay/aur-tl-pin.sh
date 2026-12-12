#!/bin/bash
# Pin an AUR checkout to the newest commit the log timestamped at least COOLDOWN_DAYS ago.
set -euo pipefail
COOLDOWN_DAYS=3
repo=$1 pkg=$2
BASE=https://aur-tl.captnemo.in
HERE=$(dirname "$(readlink -f "$0")")
cutoff=$(( $(date +%s) / 3600 * 3600 - COOLDOWN_DAYS * 86400 ))
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

die() { echo "$*" >&2; exit 1; }

[[ $pkg =~ ^[A-Za-z0-9@._+-]+$ ]] || die "bad pkgbase"
curl -sSf --max-time 20 "$BASE/v1/pkg/$pkg?before=$cutoff" > "$tmp/answer.json"
status=$(jq -r .status "$tmp/answer.json")
[[ $status == ok ]] || die "log status: $status"

commit=$(jq -r .commit "$tmp/answer.json")
bundle=$(jq -r '.bundle | split("/") | last' "$tmp/answer.json")
[[ $commit =~ ^[0-9a-f]{40}$ ]] || die "malformed commit"
[[ $bundle =~ ^[0-9]+-[0-9a-f]+\.sigstore\.json$ ]] || die "malformed bundle name"
curl -sSf --max-time 20 "$BASE/b/$bundle" > "$tmp/bundle.json"

# Trust the pinned worker key plus cosign's TUF-managed Sigstore root (TSA and Rekor); the API's own "time" is ignored.
digest=$(printf %s "aur/$pkg" | sha256sum | cut -d" " -f1)
cosign verify-blob-attestation \
  --key "$HERE/worker-1.pub" \
  --use-signed-timestamps \
  --type https://captnemo.in/aur-transparency-log/aur-published-key/v1 \
  --digest "$digest" --digestAlg sha256 \
  --bundle "$tmp/bundle.json" >/dev/null 2>&1 || die "bundle verification failed"

jq -r '.verificationMaterial.timestampVerificationData.rfc3161Timestamps[0].signedTimestamp' "$tmp/bundle.json" |
  base64 -d > "$tmp/token"
stamp=$(date -u -d "$(openssl ts -reply -in "$tmp/token" -text 2>/dev/null | sed -n 's/^Time stamp: //p')" +%s)
(( stamp <= cutoff )) || die "TSA time $stamp is newer than cutoff $cutoff"

jq -r .dsseEnvelope.payload "$tmp/bundle.json" | base64 -d |
  jq -e --arg p "$pkg" --arg c "$commit" 'any(.predicate.entries[]; .pkgbase == $p and .commit == $c)' >/dev/null ||
  die "commit not in signed predicate"

git -C "$repo" cat-file -e "$commit^{commit}" || die "commit missing from local clone"
git -C "$repo" checkout --quiet --force master
git -C "$repo" reset --quiet --hard "$commit"
srcinfo_version() { git -C "$repo" show "$1:.SRCINFO" | awk '$1=="epoch"{e=$3":"} $1=="pkgver"{v=$3} $1=="pkgrel"{r=$3} END{print e v "-" r}'; }
behind=$(git -C "$repo" rev-list --count "$commit..origin/master" 2>/dev/null || echo "?")
[[ $behind == 0 ]] && exit 0
days=$(( ($(date +%s) - stamp) / 86400 ))
newest=$(git -C "$repo" rev-parse origin/master)
new_time=$(curl -sf --max-time 10 "$BASE/v1/pkg/$pkg/commit/$newest" | jq -r 'select(.status == "ok") | .time' 2>/dev/null || true)
[[ $new_time =~ ^[0-9]+$ ]] || new_time=$(git -C "$repo" log -1 --format=%ct origin/master)
new_days=$(( ($(date +%s) - new_time) / 86400 ))
old=$(srcinfo_version "$commit") new=$(srcinfo_version origin/master)
[[ ${old%%:*} == "${new%%:*}" ]] && { old=${old#*:}; new=${new#*:}; }
if [[ -z ${NO_COLOR:-} ]]; then
  b=$'\e[1m' r=$'\e[31m' g=$'\e[32m' d=$'\e[2m' z=$'\e[0m'
else
  b= r= g= d= z=
fi
echo "${b}${pkg}${z} ${g}${new}${z} ${d}(${new_days}d old)${z} -> ${r}${old}${z} ${d}(${days}d old)${z}"
