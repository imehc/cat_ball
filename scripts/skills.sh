#!/usr/bin/env bash
# ==============================================================================
# Gomao（戈矛）项目 Skills 同步与更新脚本
#
# 功能说明：
#   1. install（默认）：根据仓库根目录的 skills-lock.json 还原并安装项目级 skills
#      到 .claude/skills/（该目录已在 .gitignore 中忽略，不提交到 Git）。
#   2. update：检查并更新当前项目的 skills 至最新版本，同时同步更新 skills-lock.json。
#   3. list：列出当前项目已安装的 skills。
#
# 使用示例：
#   ./scripts/skills.sh            # 等同于 ./scripts/skills.sh install
#   ./scripts/skills.sh install    # 按 skills-lock.json 拉取/还原对应 skills 文档
#   ./scripts/skills.sh update     # 更新项目级 skills 并刷新 skills-lock.json
#   ./scripts/skills.sh list       # 查看项目已安装的 skills 列表
# ==============================================================================

set -euo pipefail

# 定位到仓库根目录，确保在任意路径下执行脚本均生效
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_ROOT}"

# 检查 Node.js / npx 环境
if ! command -v npx >/dev/null 2>&1; then
  echo "错误：未检测到 npx，请先安装 Node.js（建议 v18+）。" >&2
  exit 1
fi

ACTION="${1:-install}"
shift || true

case "${ACTION}" in
  install|i|sync)
    if [[ ! -f "${PROJECT_ROOT}/skills-lock.json" ]]; then
      echo "错误：未找到 ${PROJECT_ROOT}/skills-lock.json，无法还原 skills。" >&2
      exit 1
    fi
    echo ">>> 正在根据 skills-lock.json 同步项目级 skills 到 .claude/skills/ ..."
    # 使用 --no-frozen-lockfile 避免非 CI 环境下误报，同时精准按锁文件还原到 claude-code
    npx --yes skills install --agent claude-code --no-frozen-lockfile "$@"
    echo ">>> 项目 skills 同步完成。"
    ;;

  update|upgrade|u)
    echo ">>> 正在更新项目级 skills 并同步更新 skills-lock.json ..."
    npx --yes skills update --project --yes "$@"
    echo ">>> 项目 skills 更新完成，请检查 skills-lock.json 变更。"
    ;;

  list|ls)
    npx --yes skills list --agent claude-code "$@"
    ;;

  -h|--help|help)
    cat <<'EOF'
用法: ./scripts/skills.sh <命令> [额外参数]

可用命令:
  install (默认)   根据 skills-lock.json 拉取/还原项目级 skills 到 .claude/skills/
  update           更新项目级 skills 至最新版本并更新 skills-lock.json
  list             查看当前项目已安装的 skills
  help             显示此帮助信息
EOF
    ;;

  *)
    echo "错误：未知命令 '${ACTION}'。运行 './scripts/skills.sh help' 查看用法。" >&2
    exit 1
    ;;
esac
