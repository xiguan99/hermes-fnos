#!/usr/bin/env bash
# hermes 上游同步 01：上游 v0.23.3 → 源码仓 pub/repo → 构建树 tree
# 关键修复：fork 0.23.1(e954e589) 把源码从 fnpack/app/hermes-src 迁到顶层 app/hermes-src，
# 那轮构建只灌旧路径 ⇒ 已发布的 0.23.0.1/0.23.1.1 里跑的是 0.22.5 核心。本脚本把 app/* 灌进 fnpack/app/*。
set -euo pipefail
BASE=/vol1/1000/work/deepseek/fnos-apps/hermes-0.23.3
UP="$BASE/upstream-build/hermes-agent-0.23.3"
REPO="$BASE/pub/repo"
TREE="$BASE/tree"
VER=0.23.3.1
[ -d "$UP" ] || { echo "上游未解包: $UP"; exit 1; }

echo "== 1) 上游 → 仓 app/hermes-src（照 fork 裁剪清单；plugins/web 保留）"
find "$UP" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true
find "$UP" -name '*.egg-info' -type d -prune -exec rm -rf {} + 2>/dev/null || true
rsync -a --delete \
  --exclude='hermes_cli/web_dist/' \
  --exclude='/apps/' --exclude='node_modules/' --exclude='/tests/' \
  --exclude='/ui-tui/' --exclude='/web/' \
  --exclude='scripts/build/' --exclude='scripts/tests/' \
  --exclude='skills/web/' --exclude='website/docs/' \
  --exclude='website/static/img/docs/' \
  "$UP/" "$REPO/app/hermes-src/"

echo "== 2) 上游 → 仓 desktop-src（= 上游根 package.json + apps/ + scripts/，留我们的 package-lock.json）"
rsync -a --delete --exclude='/node_modules/' --exclude='package-lock.json' "$UP/apps/" "$REPO/desktop-src/apps/"
# scripts/ 全量同步：apps/desktop/scripts/build.mjs 要 import 根 scripts/build/*.mjs（frontend-common.mjs 等），不可排除
rsync -a --delete "$UP/scripts/" "$REPO/desktop-src/scripts/"
cp -f "$UP/package.json" "$REPO/desktop-src/package.json"
[ -f "$UP/pnpm-workspace.yaml" ] && cp -f "$UP/pnpm-workspace.yaml" "$REPO/desktop-src/pnpm-workspace.yaml"
[ -f "$UP/pnpm-lock.yaml" ] && cp -f "$UP/pnpm-lock.yaml" "$REPO/desktop-src/pnpm-lock.yaml"
mkdir -p "$REPO/desktop-src/pm" && cp -f "$UP/pm/lock.json" "$REPO/desktop-src/pm/lock.json"

echo "== 3) 版本 $VER"
echo "$VER" > "$REPO/app/VERSION"

echo "== 4) 接链修复：仓 app/* → 仓 fnpack/app/*（覆盖式，绝不 --delete）"
# 仓 HEAD 的 fnpack/app 下除 hermes-src 外还有 fork 自维护件：server/（monitor.js 606KB、
# custom_routes.js…）、config/、ui/。顶层 app/ 里没有这些，加 --delete 会把它们删掉，
# 04 打包立刻报「✗ 缺少 app/server/monitor.js」。这里只要覆盖语义。
rsync -a \
  --exclude='hermes-src/hermes_cli/web_dist/' \
  --exclude='desktop-app/' \
  "$REPO/app/" "$REPO/fnpack/app/"

echo "== 5) 刷新构建树 ← 仓（留 dist / 已建产物 / node_modules）"
mkdir -p "$TREE"
rsync -a --delete \
  --exclude='.git/' --exclude='dist/' --exclude='/app/' --exclude='/desktop-src/' \
  --exclude='fnpack/app/hermes-src/' --exclude='fnpack/app/desktop-app/' \
  --exclude='fnpack/venv-bundle.tar.gz' \
  "$REPO/" "$TREE/"
mkdir -p "$TREE/app/desktop-web"
rsync -a --delete "$REPO/app/desktop-web/" "$TREE/app/desktop-web/"
mkdir -p "$TREE/fnpack/app/hermes-src"
# tests-js/node_modules 是上游 pnpm 安装产物，全是指向 .pnpm 的相对软链：打进包后 .pnpm 不在＝断链，
# 安装器 acl_get_file 会报「设置目录权限失败」(10234)，故树同步也排除
rsync -a --delete --exclude='hermes_cli/web_dist/' --exclude='node_modules/' "$REPO/app/hermes-src/" "$TREE/fnpack/app/hermes-src/"
mkdir -p "$TREE/desktop-src"
rsync -a --delete --exclude='/node_modules/' "$REPO/desktop-src/" "$TREE/desktop-src/"
echo "OK 01: tree VERSION=$(cat "$TREE/fnpack/app/VERSION") hermes-src 文件=$(find "$TREE/fnpack/app/hermes-src" -type f | wc -l) plugins/web=$([ -f "$TREE/fnpack/app/hermes-src/plugins/web/_common.py" ] && echo 有 || echo 无)"
