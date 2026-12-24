#!/usr/bin/env bash
# Gets what was said to VIMO and what it did, with a review that explains how
# to judge it. For Claude, ChatGPT/Codex or any developer with write access:
#
#   tools/voice_review/get.sh [folder outside the repository]
#
# Needs openssl, unzip and GitHub access that may start Actions: the gh CLI,
# or GITHUB_TOKEN and curl. Nobody has to send anything. The workflow encrypts
# the copy with a key made here for this one time.
set -euo pipefail
repo=skwatsonoff/vimo-ranch-management
flow=voice-recordings-export.yml
ref=${VIMO_REVIEW_REF:-main}
out=${1:-$(mktemp -d)}
mkdir -p "$out"
top=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
case "$(cd "$out" && pwd -P)/" in
  "$(cd "$top" && pwd -P)"/*) echo "Choose a folder outside the repository: it is public." >&2; exit 64 ;;
esac

api() { # api METHOD path [json body on stdin]
  if command -v gh > /dev/null; then
    if [ "$1" = POST ]; then gh api -X POST "$2" --input -; else gh api "$2"; fi
  else
    local body=()
    if [ "$1" = POST ]; then body=(--data-binary @-); fi
    curl -fsSL -X "$1" "https://api.github.com/$2" "${body[@]}" \
      -H "Authorization: Bearer ${GITHUB_TOKEN:?set GITHUB_TOKEN or install gh}" \
      -H 'Accept: application/vnd.github+json'
  fi
}
field() { python3 -I -c "import json,sys; d=json.load(sys.stdin); print($1)"; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$work/key.pem" 2> /dev/null
public=$(openssl pkey -in "$work/key.pem" -pubout | base64 | tr -d '\n')
tag=$(openssl rand -hex 8)
printf '{"ref":"%s","inputs":{"what":"conversations","tag":"%s","public_key":"%s"}}' "$ref" "$tag" "$public" |
  api POST "repos/$repo/actions/workflows/$flow/dispatches"

echo 'Copying the conversations (about a minute)…' >&2
run=''
for _ in $(seq 60); do
  sleep "${VIMO_REVIEW_WAIT:-5}"
  run=$(api GET "repos/$repo/actions/workflows/$flow/runs?event=workflow_dispatch&per_page=20" |
    field "next((f\"{r['id']} {r['conclusion'] or ''}\" for r in d['workflow_runs'] if r['display_title'].endswith('$tag')), '')")
  case "$run" in *' ') ;; ?*) break ;; esac
done
if [ "${run#* }" != success ]; then
  echo "The export did not finish: https://github.com/$repo/actions/runs/${run%% *}" >&2
  exit 1
fi
artifact=$(api GET "repos/$repo/actions/runs/${run%% *}/artifacts" | field "d['artifacts'][0]['id']")
api GET "repos/$repo/actions/artifacts/$artifact/zip" > "$work/copy.zip"
unzip -q "$work/copy.zip" -d "$work"
openssl pkeyutl -decrypt -inkey "$work/key.pem" -pkeyopt rsa_padding_mode:oaep -in "$work/key.bin.enc" -out "$work/key.bin"
openssl enc -d -aes-256-cbc -pbkdf2 -in "$work/rec.tgz.enc" -pass "file:$work/key.bin" |
  tar -xz -C "$out" ./conversations.json ./review.md
echo "$out/review.md"
