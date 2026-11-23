#!/usr/bin/env bash
# hermes 上游同步 02：两件前端
#   A) 上游根 pnpm 安装 + web 构建 → 灌 fnpack/app/hermes-src/hermes_cli/web_dist
#   B) desktop-src 构建 + 补自维护件 + 注入 web-shim → fnpack/app/desktop-app
set -euo pipefail
BASE=/vol1/1000/work/deepseek/fnos-apps/hermes-0.23.3
UP="$BASE/upstream-build/hermes-agent-0.23.3"
TREE="$BASE/tree"
NODE26=/vol1/1000/work/deepseek/fnos-apps/tools/node-26.12.1
STAGE="$BASE/vy/pnpm-staging"
export PATH="$NODE26/bin:$PATH"
export COREPACK_ENABLE_DOWNLOAD_PROMPT=0 COREPACK_NPM_REGISTRY=https://registry.npmmirror.com
export npm_config_registry=https://registry.npmmirror.com
export npm_config_fetch_retries=5 npm_config_fetch_retry_maxtimeout=120 npm_config_fetch_timeout=180000
[ -x "$NODE26/bin/node" ] || { echo "缺 node 26: $NODE26"; exit 1; }
node -v

echo "== A1) 上游根 pnpm install --frozen-lockfile（pnpm 由 corepack 按 pm/lock.json 取）"
corepack enable pnpm >/dev/null 2>&1 || true
corepack prepare --if-available 2>/dev/null || true
( cd "$UP" && pnpm --version && pnpm install --frozen-lockfile )

echo "== A2) web 构建 → 灌进树"
( cd "$UP" && pnpm --filter web build )
# 真实产点：上游 scripts/build/web.mjs 写的是 hermes_cli/web_dist（不是 web/dist）
WD="$UP/hermes_cli/web_dist"
[ -f "$WD/index.html" ] || { echo "web 构建产物缺 index.html: $WD"; exit 1; }
rsync -a --delete "$WD/" "$TREE/fnpack/app/hermes-src/hermes_cli/web_dist/"
echo "web_dist: $(find "$TREE/fnpack/app/hermes-src/hermes_cli/web_dist" -type f | wc -l) 个文件"

echo "== B1) 桌面 Web 构建 + 注入自维护层 → fnpack/app/desktop-app"
# 只跑自研 build-desktop-web.sh：它内部自带 node apps/desktop/scripts/build.mjs、
# 注入 web-shim.js / __HERMES_WEB_CONFIG__ 占位、裁 Electron 件、跑 patch-desktop-bundle.py。
# 桌面链的 node_modules 必须真装在 tree/desktop-src 里（workspace globs = apps/* 可见）：
# staging 软链法只装得到根 devDeps，assert-root-install 会拒。
[ -e "$TREE/desktop-src/node_modules/.pnpm" ] || { echo "树内缺 node_modules：先在 tree/desktop-src 跑 pnpm install --frozen-lockfile"; exit 1; }
cd "$TREE"
bash scripts/build-desktop-web.sh
[ -f "$TREE/fnpack/app/desktop-app/index.html" ] || { echo "desktop-app 缺 index.html"; exit 1; }
echo "desktop-app: $(find "$TREE/fnpack/app/desktop-app" -type f | wc -l) 个文件"
echo "OK 02 完成"
