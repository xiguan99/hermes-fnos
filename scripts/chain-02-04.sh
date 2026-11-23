#!/bin/bash
# hermes v0.23.3 后端链：desktop 前置 → 前端 → venv → 出包
# 注意：本脚本绝不能出现 pkill -f "02-frontend.sh" 之类宽匹配——链壳自身命令行含该串，会自杀。
set -uo pipefail
cd /vol1/1000/work/deepseek/fnos-apps/hermes-0.23.3
VY=vy

# 前置：树内安装 desktop 的 workspace 依赖（staging 软链法只装根 devDeps，会被 assert-root-install 拒）
echo "[$(date +%T)] 前置 desktop pnpm install"
NEED_INSTALL=0
if [ -L tree/desktop-src/node_modules ] || [ ! -e tree/desktop-src/node_modules/vite ]; then
  [ -e tree/desktop-src/node_modules ] || [ -L tree/desktop-src/node_modules ] && { echo "[$(date +%T)] 清掉不完整的 node_modules（含 staging 软链）"; rm -f tree/desktop-src/node_modules; }
  NEED_INSTALL=1
fi
if [ "$NEED_INSTALL" = 1 ]; then
  ( cd tree/desktop-src && \
    PATH="/vol1/1000/work/deepseek/fnos-apps/tools/node-26.12.1/bin:$PATH" \
    COREPACK_ENABLE_DOWNLOAD_PROMPT=0 \
    COREPACK_NPM_REGISTRY=https://registry.npmmirror.com \
    npm_config_registry=https://registry.npmmirror.com \
    ELECTRON_MIRROR=https://npmmirror.com/mirrors/electron/ \
    ELECTRON_BUILDER_BINARIES_MIRROR=https://npmmirror.com/mirrors/electron-builder-binaries/ \
    COREPACK_ENABLE_STRICT=0 \
    corepack pnpm install --frozen-lockfile ) \
    > "$VY/desktop-01.log" 2>&1
  rc=$?
  echo "[$(date +%T)] desktop install rc=$rc  node_modules=$(ls tree/desktop-src/node_modules 2>/dev/null | wc -l) apps=$(ls tree/desktop-src/apps/desktop/node_modules 2>/dev/null | wc -l)"
  [ "$rc" = 0 ] || { tail -15 "$VY/desktop-01.log"; exit 1; }
fi

echo "[$(date +%T)] 02 前端（web + desktop bundle）"
bash scripts/02-frontend.sh > "$VY/frontend-2333-2.log" 2>&1
rc=$?
echo "[$(date +%T)] 02 rc=$rc"
[ "$rc" = 0 ] || { tail -25 "$VY/frontend-2333-2.log"; exit 1; }

echo "[$(date +%T)] 03 venv"
bash scripts/03-venv.sh > "$VY/venv-2333.log" 2>&1
rc=$?
echo "[$(date +%T)] 03 rc=$rc"
[ "$rc" = 0 ] || { tail -25 "$VY/venv-2333.log"; exit 1; }

echo "[$(date +%T)] 04 打包"
bash scripts/04-pack.sh > "$VY/pack-2333.log" 2>&1
rc=$?
echo "[$(date +%T)] 04 rc=$rc"
[ "$rc" = 0 ] || { tail -30 "$VY/pack-2333.log"; exit 1; }

ls -la tree/dist/*.fpk
echo "[$(date +%T)] 全链完成"
