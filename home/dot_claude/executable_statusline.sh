#!/usr/bin/env bash
# Claude Code status line
# 布局:  <目录> on <git分支*>  │  <模型> · ctx <Nk> <用量%>  │  5h <额度%> ⟳<重置> · 7d <额度%> ⟳<重置>
# 字段取自官方 statusLine schema(https://code.claude.com/docs/en/statusline):
#   .context_window.{total_input_tokens, used_percentage}      ← 上下文用量(预算好的)
#   .rate_limits.{five_hour,seven_day}.{used_percentage, resets_at}  ← 订阅额度(Pro/Max,首个请求后)
#   .cost.total_cost_usd  ← 无额度数据时回退显示

input=$(cat)

# ---- 一次 jq 解析:每字段一行(换行分隔,空字段=空行,逐行 read,bash 3.2 兼容)----
{
  IFS= read -r model
  IFS= read -r ctx_tokens
  IFS= read -r ctx_pct
  IFS= read -r fh_p
  IFS= read -r fh_r
  IFS= read -r sd_p
  IFS= read -r sd_r
  IFS= read -r cost
  IFS= read -r cur_dir
  IFS= read -r proj_dir
} < <(printf '%s' "$input" | jq -r '
  [ (.model.display_name // "Claude"),
    (.context_window.total_input_tokens // "" | tostring),
    (.context_window.used_percentage     // "" | tostring),
    (.rate_limits.five_hour.used_percentage // "" | tostring),
    (.rate_limits.five_hour.resets_at       // "" | tostring),
    (.rate_limits.seven_day.used_percentage // "" | tostring),
    (.rate_limits.seven_day.resets_at       // "" | tostring),
    (.cost.total_cost_usd // 0 | tostring),
    (.workspace.current_dir // .cwd // ""),
    (.workspace.project_dir // "")
  ] | .[]')

# ---- 颜色 ----
RESET=$'\033[0m'; DIM=$'\033[2m'
BLUE=$'\033[34m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'
RED=$'\033[31m'; CYAN=$'\033[36m'; MAGENTA=$'\033[35m'

# 按百分比上色:<50 绿 / <80 黄 / 其余红
color_pct() {
  local p=${1%.*}
  [ "$p" -ge 80 ] 2>/dev/null && { printf '%s' "$RED"; return; }
  [ "$p" -ge 50 ] 2>/dev/null && { printf '%s' "$YELLOW"; return; }
  printf '%s' "$GREEN"
}

# 百分比是否有效(0-100 整数部分);防 issue #52326:无数据时 used_percentage 会返回 epoch 大数
valid_pct() {
  local p=${1%.*}
  [ -n "$p" ] && [ "$p" -ge 0 ] 2>/dev/null && [ "$p" -le 100 ] 2>/dev/null
}

# epoch 秒 → "还剩多久"
eta() {
  local target=${1%.*} now secs d h m
  [ -z "$target" ] && return
  [ "$target" -gt 100000000000 ] 2>/dev/null && target=$(( target / 1000 ))   # 容错:毫秒
  now=$(date +%s); secs=$(( target - now ))
  [ "$secs" -le 0 ] && { printf 'now'; return; }
  d=$(( secs/86400 )); h=$(( (secs%86400)/3600 )); m=$(( (secs%3600)/60 ))
  if   [ "$d" -gt 0 ]; then printf '%dd%dh' "$d" "$h"
  elif [ "$h" -gt 0 ]; then printf '%dh%dm' "$h" "$m"
  else printf '%dm' "$m"; fi
}

# 渲染一个额度窗口(label / 百分比 / resets_at)→ 追加到 seg_limit
render_limit() {
  local label=$1 p=$2 r=$3 pi e
  valid_pct "$p" || return
  pi=$(printf '%.0f' "$p" 2>/dev/null)
  seg_limit="${seg_limit} ${DIM}·${RESET} ${DIM}${label}${RESET} $(color_pct "$pi")${pi}%${RESET}"
  e=$(eta "$r"); [ -n "$e" ] && seg_limit="${seg_limit} ${DIM}⏳ ${e}${RESET}"
}

# ---- git 分支 + 脏标记 + 仓库根 ----
seg_git=""; repo_top=""
if [ -n "$cur_dir" ] && git -C "$cur_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  repo_top=$(git -C "$cur_dir" rev-parse --show-toplevel 2>/dev/null)
  branch=$(git -C "$cur_dir" branch --show-current 2>/dev/null)
  [ -z "$branch" ] && branch=$(git -C "$cur_dir" rev-parse --short HEAD 2>/dev/null)
  dirty=""; [ -n "$(git -C "$cur_dir" status --porcelain 2>/dev/null)" ] && dirty="${YELLOW}*${RESET}"
  seg_git=" ${DIM}on${RESET} ${MAGENTA}${branch}${RESET}${dirty}"
fi

# ---- 目录:只显示项目(仓库)名,不管在哪个子目录 ----
proj_name=""
if   [ -n "$repo_top" ];  then proj_name=$(basename "$repo_top")
elif [ -n "$proj_dir" ];  then proj_name=$(basename "$proj_dir")
elif [ -n "$cur_dir" ];   then proj_name=$(basename "$cur_dir")
fi
seg_dir="${BLUE}${proj_name}${RESET}"

# ---- 上下文用量(官方预算值)----
seg_ctx=""
if valid_pct "$ctx_pct"; then
  pi=$(printf '%.0f' "$ctx_pct" 2>/dev/null)
  ktxt=""
  [ -n "$ctx_tokens" ] && [ "${ctx_tokens%.*}" -gt 0 ] 2>/dev/null && ktxt="$(( ${ctx_tokens%.*} / 1000 ))k "
  seg_ctx=" ${DIM}· ctx${RESET} $(color_pct "$pi")${ktxt}${pi}%${RESET}"
fi

# ---- 订阅额度:5h / 7d ----
seg_limit=""
render_limit "5h" "$fh_p" "$fh_r"
render_limit "7d" "$sd_p" "$sd_r"

# ---- 无有效额度数据时回退显示累计花费 ----
seg_cost=""
if [ -z "$seg_limit" ]; then
  cost_fmt=$(printf '%.2f' "$cost" 2>/dev/null)
  [ -n "$cost_fmt" ] && [ "$cost_fmt" != "0.00" ] && seg_cost=" ${DIM}·${RESET} ${GREEN}\$${cost_fmt}${RESET}"
fi

# ---- 输出 ----
printf '%s%s %s│%s %s%s%s%s%s%s' \
  "$seg_dir" "$seg_git" "$DIM" "$RESET" \
  "$CYAN" "$model" "$RESET" \
  "$seg_ctx" "$seg_limit" "$seg_cost"
