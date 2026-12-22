#!/usr/bin/env bash
# 在 Linux 服务器上安装 bailian-cli 到 /opt/bailian-cli
# 适用：有 node（v18+）但可能没有 npm 的机器（仅有 corepack 亦可）
# 用法：sudo bash install-bailian-cli.sh [版本号，默认 latest]
set -euo pipefail

VERSION="${1:-latest}"
PREFIX="${BAILIAN_PREFIX:-/opt/bailian-cli}"
TMP="$(mktemp -d /opt/npm-bootstrap.XXXXXX 2>/dev/null || mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if ! command -v node >/dev/null 2>&1; then
  echo "[!] node not found. Install Node.js 18+ first." >&2
  exit 1
fi
echo "[*] node: $(node -v)  npm: $(command -v npm || echo '(none)')"

# 1) 准备 npm-cli.js：有 npm 直接用；没有就下载 npm tarball 解包
NPM_CLI=""
if command -v npm >/dev/null 2>&1; then
  NPM_CLI="$(dirname "$(readlink -f "$(command -v npm)")")/npm-cli.js"
  [ -f "$NPM_CLI" ] || NPM_CLI=""
fi
if [ -z "$NPM_CLI" ]; then
  NPM_VER="10.9.2"
  echo "[*] npm not found, downloading npm-${NPM_VER}.tgz ..."
  curl -fsSL "https://registry.npmjs.org/npm/-/npm-${NPM_VER}.tgz" -o "$TMP/npm.tgz"
  tar -xzf "$TMP/npm.tgz" -C "$TMP"
  NPM_CLI="$TMP/package/bin/npm-cli.js"
fi

# 2) 安装 bailian-cli
echo "[*] installing bailian-cli@${VERSION} into ${PREFIX} ..."
mkdir -p "$PREFIX"
node "$NPM_CLI" install --prefix "$PREFIX" --no-audit --no-fund "bailian-cli@${VERSION}"

# 3) 验证
BL="$PREFIX/node_modules/.bin/bl"
if [ -x "$BL" ] || [ -f "$BL" ]; then
  echo "[+] installed: $BL"
  "$BL" --version 2>/dev/null || true
else
  echo "[!] bl not found at $BL" >&2
  exit 1
fi
echo "[+] done. Next: copy ~/.bailian to the service HOME (see docs/DEPLOY_ECS.md)."
