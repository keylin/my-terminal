#!/bin/bash
# Status line, restyled to match the reference layout:
#   the-one on main │ Fable 5.1 (high) · ctx 52k 5% · 5h 83% ⏳ 2h22m · 7d 13% ⏳ 1d9h
#
# History: originally converted from ~/.bashrc PS1 (user@host:path), later
# recolored to match the zsh/Starship theme, had user@host removed, and is
# now restructured into "dir on branch │ model (effort) · ctx · 5h · 7d".
# Any field that isn't available in the statusline JSON stdin is omitted
# gracefully (including its separator).
#
# Palette:
#   directory     bold cyan   (\033[1;36m) - matches Starship [directory] default
#   git branch    bold purple (\033[1;35m) - matches Starship [git_branch] default
#   model         bold blue   (\033[1;34m) - clearly distinct from dir/branch
#   effort/think  magenta     (\033[0;35m)
#   ctx usage     yellow      (\033[0;33m)
#   rate limits   red         (\033[0;31m)
#   separators    dim gray    (\033[2;37m) for " on ", " │ ", " · "

input=$(cat)
cwd=$(echo "$input" | jq -r '.workspace.current_dir // .cwd')

DIM=$'\033[2;37m'
RESET=$'\033[0m'
DIR_C=$'\033[1;36m'
BRANCH_C=$'\033[1;35m'
MODEL_C=$'\033[1;34m'
EFFORT_C=$'\033[0;35m'
CTX_C=$'\033[0;33m'
LIMIT_C=$'\033[0;31m'

# ─── Directory + git branch ──────────────────────────────
# Show only the leaf folder name (basename), not the full path
display_dir=$(basename "$cwd")
# --no-optional-locks avoids contending with other git processes; omit
# the branch segment entirely if this isn't a git repo (or git is absent).
branch=$(git -C "$cwd" --no-optional-locks branch --show-current 2>/dev/null)

out="${DIR_C}${display_dir}${RESET}"
if [ -n "$branch" ]; then
    out+=" ${DIM}on${RESET} ${BRANCH_C}${branch}${RESET}"
fi

# ─── Helper: format seconds as a compact duration (e.g. 2h22m, 1d9h) ────
fmt_duration() {
    local secs=$1
    (( secs < 0 )) && secs=0
    local d=$(( secs / 86400 ))
    local h=$(( (secs % 86400) / 3600 ))
    local m=$(( (secs % 3600) / 60 ))
    if (( d > 0 )); then
        printf '%dd%dh' "$d" "$h"
    elif (( h > 0 )); then
        printf '%dh%dm' "$h" "$m"
    else
        printf '%dm' "$m"
    fi
}

now=$(date +%s)
segments=()

# ─── Model (+ effort/thinking) ───────────────────────────
model=$(echo "$input" | jq -r '.model.display_name // empty')
if [ -n "$model" ]; then
    seg="${MODEL_C}${model}${RESET}"
    effort=$(echo "$input" | jq -r '.effort.level // empty')
    if [ -n "$effort" ]; then
        seg+=" ${EFFORT_C}(${effort})${RESET}"
    elif [ "$(echo "$input" | jq -r '.thinking.enabled // false')" = "true" ]; then
        seg+=" ${EFFORT_C}(thinking)${RESET}"
    fi
    segments+=("$seg")
fi

# ─── Context usage ────────────────────────────────────────
used_tokens=$(echo "$input" | jq -r '.context_window.total_input_tokens // empty')
used_pct=$(echo "$input" | jq -r '.context_window.used_percentage // empty')
if [ -n "$used_tokens" ] || [ -n "$used_pct" ]; then
    seg="${CTX_C}ctx"
    if [ -n "$used_tokens" ]; then
        tokens_k=$(( (used_tokens + 500) / 1000 ))
        seg+=" ${tokens_k}k"
    fi
    if [ -n "$used_pct" ]; then
        pct_r=$(printf '%.0f' "$used_pct")
        seg+=" ${pct_r}%"
    fi
    seg+="${RESET}"
    segments+=("$seg")
fi

# ─── Rate limits / usage quota ───────────────────────────
five_pct=$(echo "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty')
five_reset=$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // empty')
if [ -n "$five_pct" ]; then
    five_pct_r=$(printf '%.0f' "$five_pct")
    seg="${LIMIT_C}5h ${five_pct_r}%"
    if [ -n "$five_reset" ]; then
        remain=$(fmt_duration $(( ${five_reset%.*} - now )))
        seg+=" ⏳ ${remain}"
    fi
    seg+="${RESET}"
    segments+=("$seg")
fi

week_pct=$(echo "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty')
week_reset=$(echo "$input" | jq -r '.rate_limits.seven_day.resets_at // empty')
if [ -n "$week_pct" ]; then
    week_pct_r=$(printf '%.0f' "$week_pct")
    seg="${LIMIT_C}7d ${week_pct_r}%"
    if [ -n "$week_reset" ]; then
        remain=$(fmt_duration $(( ${week_reset%.*} - now )))
        seg+=" ⏳ ${remain}"
    fi
    seg+="${RESET}"
    segments+=("$seg")
fi

# ─── Assemble: dir[ on branch][ │ seg1 · seg2 · ...] ─────
if [ "${#segments[@]}" -gt 0 ]; then
    out+=" ${DIM}│${RESET} "
    for i in "${!segments[@]}"; do
        if [ "$i" -gt 0 ]; then
            out+=" ${DIM}·${RESET} "
        fi
        out+="${segments[$i]}"
    done
fi

printf '%s' "$out"
