#!/usr/bin/env bash
# hermes 上游同步 04：写 install-stamp + 出 fpk（agent；面板另走面板链）
set -euo pipefail
BASE=/vol1/1000/work/deepseek/fnos-apps/hermes-0.23.3
TREE="$BASE/tree"
REPO="$BASE/pub/repo"
VER=$(tr -d '[:space:]' < "$TREE/fnpack/app/VERSION")
UP_VER=$(echo "$VER" | cut -d. -f1-3)
BRANCH=$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null || echo fnos)
COMMIT=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo fnos-build)
echo "版本 $VER (上游 $UP_VER) 分支 $BRANCH commit $COMMIT"
STAMP="$TREE/fnpack/app/hermes-src/install-stamp.json"
python3 "$TREE/fnpack/app/hermes-src/scripts/write_install_stamp.py" --output "$STAMP" \
  --commit "$COMMIT" --branch "$BRANCH" \
  --base-version "$UP_VER" --display-version "$UP_VER" \
  --distance 0 --source build --distribution desktop-app \
  --update-mechanism app-installer
echo "stamp: $(head -c 200 "$STAMP")"
cd "$TREE"
# 出包前必清 node_modules：安装器设目录权限会遍历全树 acl_get_file，断链直接导致
# 「设置目录权限失败」= 10234:set app dir permissions failed: acl_get_file failed（2026-11-23 实测）
# 运行时不需要 node_modules（0.23.1.1 包内 0 条，运行正常）
find fnpack/app -depth -type d -name node_modules -exec rm -rf {} + 2>/dev/null || true
BL="$(find fnpack/app -xtype l | wc -l)"
if [ "$BL" != "0" ]; then
  find fnpack/app -xtype l | head -10 | sed 's/^/  断链 /'
  echo "✗ 出包树内有 $BL 条断链：安装器会报「设置目录权限失败」(10234 acl_get_file failed)，终止"
  exit 1
fi
echo "✓ 出包树无 node_modules、无断链"
bash "scripts/build-fpk.sh" agent
ls -l "$TREE/dist/"
