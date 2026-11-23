#!/usr/bin/env bash
# hermes 上游同步 03：venv 包（包内自带 CPython 3.14 + 全量依赖）
set -euo pipefail
BASE=/vol1/1000/work/deepseek/fnos-apps/hermes-0.23.3
TREE="$BASE/tree"
export UV="${HERMES_UV:-/vol1/1000/work/deepseek/fnos-apps/tools/uv-0.13.5/uv}"
export UV_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple
export PYRT_DIR=/tmp/pyrt
[ -x "$UV" ] || { echo "缺 uv: $UV"; exit 1; }
# CPython 3.14 运行时：0.23.1 用 /tmp/pyrt；把 0.23.1 的 pyrt 缓存接过来免重下。
# 源里 cpython-3.14-linux-x86_64-gnu 是指向 cpython-3.14.7-linux-x86_64-gnu 的**符号链接**，
# uv 要把这个名字建成链接（rename 一个临时 file 过去）：
#   - cp -r -l 会跟成实体目录 → cp -a 报 "cannot overwrite directory ... with non-directory"
#   - 目录残留还会让 uv 报 "failed to rename ... Is a directory (os error 21)"
# ⇒ 每次从空目录起，用 cp -al（硬链文件、保留符号链接）忠实复刻源结构。
rm -rf /tmp/pyrt
mkdir -p /tmp/pyrt
cp -al /vol1/1000/work/deepseek/fnos-apps/hermes-0.23.1/pyrt/. /tmp/pyrt/ 2>/dev/null \
  || cp -a /vol1/1000/work/deepseek/fnos-apps/hermes-0.23.1/pyrt/. /tmp/pyrt/
[ -L /tmp/pyrt/cpython-3.14-linux-x86_64-gnu ] || echo "提示：/tmp/pyrt 的 3.14 链接不是符号链接，uv 可能报 Is a directory"
cd "$TREE"
bash "scripts/build-venv-bundle.sh"
ls -l "$TREE/fnpack/venv-bundle.tar.gz"
