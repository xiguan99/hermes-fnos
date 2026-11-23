#!/bin/bash
# ═══════════════════════════════════════════════════════════════════
# 生成 hermes-agent 的内置运行时包 fnpack/venv-bundle.tar.gz
#
# 为什么要自带 Python 3.14：
#   上游 hermes 0.22.5 起，pyproject.toml 里 49 处依赖标记为
#   `; python_version >= '3.14'`，并明写「3.11 只是安装桥，运行必须是 3.14」。
#   系统只有 3.11/3.12 → 只装到 76 个包（应有 255 个），网关起来就
#   ModuleNotFoundError: No module named 'rich'。
#   所以在包里带一份 CPython 3.14（python-build-standalone）+ 完整 venv。
#
# 产物结构（解压到 DATA_DIR 后）：
#   venv/.base/                       CPython 3.14.7 独立运行时
#   venv/{bin,lib,pyvenv.cfg}         uv sync 出来的 venv（255 包）
#   venv_fixup.py                     安装时重写路径用的补丁脚本
#
# 用法：./scripts/build-venv-bundle.sh
# 前置：uv（/vol1/@appcenter/hermes-agent/bin/uv 或 PATH 里的 uv）
# ═══════════════════════════════════════════════════════════════════
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${ROOT}/fnpack/app/hermes-src"
OUT="${ROOT}/fnpack/venv-bundle.tar.gz"
PY_VER="${PY_VER:-3.14}"
UV="${UV:-/vol1/@appcenter/hermes-agent/bin/uv}"
[ -x "$UV" ] || UV="$(command -v uv)"
# 运行时放持久目录，不放 /tmp：构建产物 .base 随包发布，构建机 /tmp 被清不能影响可复现性
PYRT_DIR="${PYRT_DIR:-${ROOT}/../pyrt}"
WORK="${WORK:-/tmp/hermes-venv-build}"
VENV="${WORK}/venv"
STAGE="${WORK}/stage"
IDX="${UV_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}"

export UV_PYTHON_INSTALL_DIR="${PYRT_DIR}"
export UV_INDEX_URL="${IDX}"
export UV_LINK_MODE=copy

echo "── 1. 准备 CPython ${PY_VER} 独立运行时 ──"
"$UV" python install "$PY_VER" 2>&1 | tail -2
PYBIN="$(ls -d "${PYRT_DIR}"/cpython-${PY_VER}*-linux-x86_64-gnu 2>/dev/null | grep -v freethreaded | head -1)"
# 必须是真身目录：uv 会在 PYRT_DIR 里留 cpython-3.14-linux-x86_64-gnu 这种符号链接，
# 它字典序排在 cpython-3.14.7-... 前面（'-' 0x2D < '.' 0x2E），head -1 会取到链接本身；
# 符号链接被 cp -a 原样拷进 .base，包就变成「.base -> 构建机 /tmp」，装机后指向不存在的目录。
PYBIN="$(readlink -f "${PYBIN}")"
[ -n "${PYBIN}" ] && [ -x "${PYBIN}/bin/python${PY_VER}" ] || { echo "✗ 找不到 ${PY_VER} 运行时" >&2; exit 1; }
[ -d "${PYBIN}" ] && [ ! -L "${PYBIN}" ] || { echo "✗ PYBIN 不是真身目录（readlink -f 后仍是链接）：${PYBIN}" >&2; exit 1; }
echo "   运行时：${PYBIN} ($(du -sh "${PYBIN}" | cut -f1))"

echo "── 2. 按 uv.lock 装全量依赖（--frozen，含 all + voice extra）──"
rm -rf "${VENV}" "${STAGE}"
mkdir -p "${WORK}" "${STAGE}/venv"
( cd "${SRC}" && UV_PROJECT_ENVIRONMENT="${VENV}" "$UV" sync --frozen \
    --python "${PYBIN}/bin/python${PY_VER}" --no-dev --extra all --extra voice 2>&1 | tail -5 )
PKGS=$(ls "${VENV}/lib/python${PY_VER}/site-packages" | wc -l)
echo "   site-packages 条目数：${PKGS}"
"${VENV}/bin/python3" -c "import rich, openai, httpx, pydantic, ruamel.yaml; print('   imports OK')"
# api_server 可用性硬门：网关的 platforms/api_server.py 在模块导入时用 try/except 定格
# AIOHTTP_AVAILABLE，一旦为 False 整个进程周期 api_server 适配器都不注册（API_SERVER_PORT 不监听），
# 装机表现为「gateway running / healthy:false」+ 日志 API Server: aiohttp not installed（2026-11-23 实测）。
"${VENV}/bin/python3" - <<'PY'
import gateway.platforms.api_server as a
assert a.AIOHTTP_AVAILABLE, "AIOHTTP_AVAILABLE 为 False：api_server 适配器不会注册，8742 不监听"
print("   api_server OK（AIOHTTP_AVAILABLE=True，DEFAULT_PORT=%s）" % a.DEFAULT_PORT)
PY
[ "$("${VENV}/bin/python3" --version | awk '{print $2}' | cut -d. -f1-2)" = "$(echo ${PY_VER} | cut -d. -f1-2)" ] \
  || { echo "✗ venv 解释器版本不是 ${PY_VER}" >&2; exit 1; }

echo "── 3. 瘦身（只删缓存/测试数据，不动依赖）──"
find "${VENV}" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true
find "${VENV}" -name '*.pyc' -delete 2>/dev/null || true
rm -rf "${VENV}"/lib/python${PY_VER}/site-packages/{pip/_vendor/distlib/t32.exe,pip/_vendor/distlib/t64.exe} 2>/dev/null || true

echo "── 3b. 写入 sitecustomize（解释器启动期预导入 aiohttp）──"
# 网关 platforms/api_server.py 的 AIOHTTP_AVAILABLE 在模块导入时 try/except 定格，
# 冷启动那次导入一旦失败，整个进程周期 api_server 适配器都不注册 → API_SERVER_PORT 不监听、
# 面板长期 healthy:false。site 阶段先导入一次，后续导入直接命中 sys.modules，判据恒真。
# 实测代价约 0.19 s（0.24 s vs 空解释器 0.05 s），只影响 python 进程启动。
# 关闭开关：HERMES_NO_AIOHTTP_PREIMPORT=1
SP_DIR="${VENV}/lib/python${PY_VER}/site-packages"
cat > "${SP_DIR}/sitecustomize.py" <<'PY'
"""fnOS 打包件：解释器启动期预导入 aiohttp。

网关的 gateway/platforms/api_server.py 在模块导入时用
    try: from aiohttp import web
    except ImportError: AIOHTTP_AVAILABLE = False
把可用性定格在整个进程周期上：那次导入一旦失败，api_server 适配器就不注册，
API_SERVER_PORT 永不监听（面板表现为 gateway running:true / healthy:false，
日志 WARNING gateway.run: API Server: aiohttp not installed）。

在 site 阶段先导入一次，让后续所有导入直接命中 sys.modules，消除该竞态。
不需要时设 HERMES_NO_AIOHTTP_PREIMPORT=1 关闭；本文件不打印任何东西。
"""
import os as _os

if _os.environ.get("HERMES_NO_AIOHTTP_PREIMPORT") != "1":
    try:
        import aiohttp as _  # noqa: F401
        del _
    except Exception:
        pass
PY
[ -d "${STAGE}/venv/lib/python${PY_VER}/site-packages" ] || mkdir -p "${STAGE}/venv/lib/python${PY_VER}/site-packages"
cp "${SP_DIR}/sitecustomize.py" "${STAGE}/venv/lib/python${PY_VER}/site-packages/sitecustomize.py"

echo "── 4. 放入运行时并组装 ──"
# 运行时必须以「真身目录」入包：cp -a 会把符号链接原样拷进 .base，装机后 .base 指向构建机路径，
# 基座随构建机 /tmp 过期即失效（2026-11-23 装机实测 du -sh .base = 4.0K）
rm -rf "${STAGE}/venv/.base"
mkdir -p "${STAGE}/venv/.base"
cp -aL "${PYBIN}/." "${STAGE}/venv/.base/"
rm -rf "${STAGE}/venv/.base/lib/python${PY_VER}/test" \
       "${STAGE}/venv/.base/lib/python${PY_VER}/ensurepip" \
       "${STAGE}/venv/.base/include" 2>/dev/null || true
# venv 本体（不含自带 .base）
( cd "${VENV}" && tar cf - --exclude=.base . ) | ( cd "${STAGE}/venv" && tar xf - )
cp "${ROOT}/scripts/venv_fixup.py" "${STAGE}/venv_fixup.py"
chmod +x "${STAGE}/venv_fixup.py"
# 记录构建机路径，安装期 venv_fixup.py 据此把写死的路径改到真实安装位置
python3 - "${STAGE}/venv_build_info.json" "${VENV}" "${SRC}" <<'PY'
import json, sys
out, venv, src = sys.argv[1:4]
json.dump({"oldVenv": venv, "oldSrc": src}, open(out, "w"), ensure_ascii=False, indent=2)
PY

echo "── 5. 打 tar.gz ──"
rm -f "${OUT}"
tar czf "${OUT}" -C "${STAGE}" venv venv_fixup.py venv_build_info.json
SIZE=$(stat -c %s "${OUT}")
echo "✓ ${OUT}  ${SIZE} B ($(du -h "${OUT}" | cut -f1))  sha256=$(sha256sum "${OUT}" | awk '{print $1}')"
echo "   展开体积：$(du -sh "${STAGE}/venv" | cut -f1)"

echo "── 6. 包体自洽门禁 ──"
# 注意：`tar tzf | grep -q` 在 pipefail 下会被 grep 提前关管道打成 SIGPIPE（退出码 141），
# 成功的构建会被判失败 ⇒ 先一次性取列表，再对变量做匹配。
TARLIST="$(tar tzf "${OUT}")"
# 6a. 运行时真身必须在包里（不能只有一个指向构建机的符号链接）
grep -q "^venv/\.base/bin/python3\.\(14\|3\)$" <<<"${TARLIST}" \
  || { echo "✗ 包内缺 venv/.base/bin/python3.14：bundle 不自洽，装机后解释器基座指向构建机路径" >&2; exit 1; }
# 6b. 包内符号链接一律不得指向包外（装机后必然失效）
# 例外：venv/bin/{python,python3,python3.14} 是 uv 建 venv 时写死的构建机链接，
#       装机期由 venv_fixup.py 的 fix_symlinks 改成指向 .base 的相对链接（已实测）。
LEAK="$(python3 - "${STAGE}/venv" <<'PY'
import os, sys
root = os.path.realpath(sys.argv[1])
ALLOW = {"bin/python", "bin/python3", "bin/python3.14"}
bad = []
for dirpath, dirnames, filenames in os.walk(root):
    for n in list(dirnames) + filenames:
        p = os.path.join(dirpath, n)
        if os.path.islink(p):
            rel = os.path.relpath(p, root)
            t = os.path.realpath(p)
            if t != root and not t.startswith(root + os.sep):
                if rel in ALLOW:
                    continue
                bad.append(rel + " -> " + os.readlink(p))
print("\n".join(sorted(bad)))
PY
)"
if [ -n "${LEAK}" ]; then
  echo "${LEAK}" | head -20 | sed 's/^/  包外链接 /' >&2
  echo "✗ bundle 内有指向包外的符号链接（上面列出），装机后必失效" >&2
  exit 1
fi
echo "   已允许 uv 原生链接 venv/bin/{python,python3,python3.14}（装机期 fix_symlinks 改相对）"
# 6c. sitecustomize 随包落地
grep -q "^venv/lib/python${PY_VER}/site-packages/sitecustomize.py$" <<<"${TARLIST}" \
  || { echo "✗ 包内缺 sitecustomize.py（预导入 aiohttp 的修复未随包发布）" >&2; exit 1; }
echo "✓ bundle 自洽：自带运行时真身、sitecustomize 就位、无指向包外的符号链接"
