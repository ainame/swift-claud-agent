#!/usr/bin/env bash
# Extract the published TypeScript Claude Agent SDK type definitions for
# reference. The package is proprietary: extract it outside this repository,
# read the .d.ts files only, and never commit or copy its contents.
#
# Usage: Scripts/fetch_typescript_types.sh <out-dir> [version]
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "usage: $0 <out-dir> [version]" >&2
  exit 64
fi

repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
out_dir="$1"
version="${2:-latest}"

mkdir -p "$out_dir"
out_abs="$(cd "$out_dir" && pwd -P)"
case "$out_abs/" in
  "$repo_root/"*)
    echo "error: refusing to extract inside the repository ($out_abs)" >&2
    exit 65
    ;;
esac

cd "$out_abs"
rm -rf package ./*.tgz
tarball="$(npm pack "@anthropic-ai/claude-agent-sdk@${version}" --silent | tail -1)"
tar xzf "$tarball" package/package.json package/sdk.d.ts package/sdk-tools.d.ts
resolved="$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' package/package.json | head -1)"
echo "Extracted @anthropic-ai/claude-agent-sdk@${resolved} type definitions to ${out_abs}/package"
