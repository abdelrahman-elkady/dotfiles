#!/usr/bin/env bash
# Claude Code status line — two-line, Starship-flavoured.
#
#   line 1:  MODEL effort │ Context: [████▒▒▒▒▒▒] 250k/1M (25%) │ Compact: … │ Cache: 5:36 PM    Limit: [█████▒▒▒▒▒] N% · Xh Ym left
#   line 2:  repo-anchored cwd  │  branch ⑂ worktree   (cwd is full path with ~ when outside a git repo)
#
# Both gauges share one render_bar widget. The context bar's fill tracks the % of
# the window used, coloured by the RAW used-token count (100k/150k/200k thresholds).
# The right-aligned 5-hour Limit bar's fill+colour track the quota % (50/75/90),
# followed by the exact % and the time until reset; the "Xh Ym left" tail drops
# once the window has reset. With no 5-hour window in the payload (5-hour limit
# waived) the weekly window takes its place, labelled "Weekly:".
#
# This runs on every render, so the helpers below set $REPLY (or use `printf -v`)
# instead of printing — call sites avoid a $()-subshell fork on the hot path.
input=$(</dev/stdin)

# ── Tunables ────────────────────────────────────────────────────────────────
BAR_WIDTH=20          # cells in the context bar
BAR_FILL='█'          # filled cell  (U+2588)
BAR_EMPTY='▒'         # empty cell   (U+2592)
BRANCH_GLYPH=$'\xee\x82\xa0'  # U+E0A0 powerline branch — byte-encoded so this PUA glyph survives editors; rendered via the PowerlineSymbols font
WT_GLYPH='⑂'          # U+2442 fork — marks a linked git worktree (swap for a nerd-font worktree icon if you prefer)
MARGIN=4              # right-align safety margin (Claude's render area < raw cols)

# ── Colours (literal \033 — expanded with %b at print time) ──────────────────
C_RESET='\033[00m'
C_MODEL='\033[01;33m'        # yellow bold
C_BRANCH='\033[31m'          # red
C_WORKTREE='\033[38;5;37m'   # teal — linked-worktree name beside the branch
C_CWD='\033[01;34m'          # blue bold
C_GREY='\033[38;5;245m'      # separators / labels
C_DIM='\033[02;37m'          # dim grey numerals
C_EMPTY='\033[38;5;240m'     # unfilled bar cells
C_COLD='\033[01;36m'         # cyan bold — prompt cache gone cold
GRADE_GREEN='\033[01;32m'
GRADE_YELLOW='\033[01;33m'
GRADE_ORANGE='\033[1;38;5;208m'
GRADE_RED='\033[01;31m'
GRADE_MAX='\033[01;38;5;201m'   # hot magenta — one tier above red, for effort:max

sep=" ${C_GREY}│${C_RESET} "  # inter-segment divider on line 1

# ── Helpers (set $REPLY; no subshell forks) ──────────────────────────────────
# Map an ascending integer onto the green→yellow→orange→red ladder. Thresholds
# are passed low→high; the 2>/dev/null lets a non-integer value fall through to
# green. Used by both the context bar (raw tokens) and the rate limit (%).
grade_color() {  # value  t_yellow  t_orange  t_red
    if   [ "$1" -ge "$4" ] 2>/dev/null; then REPLY=$GRADE_RED
    elif [ "$1" -ge "$3" ] 2>/dev/null; then REPLY=$GRADE_ORANGE
    elif [ "$1" -ge "$2" ] 2>/dev/null; then REPLY=$GRADE_YELLOW
    else                                      REPLY=$GRADE_GREEN
    fi
}

# Map the reasoning-effort tier onto its own hot ladder: the higher the effort,
# the hotter the colour, with `max` sitting one step above red on bright magenta.
# Anything unrecognised (or an unsupported-model empty string) falls to grey.
effort_color() {  # level
    case "$1" in
        low)    REPLY=$GRADE_GREEN  ;;
        medium) REPLY=$GRADE_YELLOW ;;
        high)   REPLY=$GRADE_ORANGE ;;
        xhigh)  REPLY=$GRADE_RED    ;;
        max)    REPLY=$GRADE_MAX    ;;
        *)      REPLY=$C_GREY       ;;
    esac
}

# Format a token count compactly: 850 -> 850, 250000 -> 250k, 1000000 -> 1M.
fmt_tokens() {
    local n=$1
    if [ "$n" -ge 1000000 ]; then
        local m=$(( n / 1000000 )) frac=$(( (n % 1000000) / 100000 ))
        [ "$frac" -eq 0 ] && REPLY="${m}M" || REPLY="${m}.${frac}M"
    elif [ "$n" -ge 1000 ]; then
        REPLY="$(( (n + 500) / 1000 ))k"
    else
        REPLY="$n"
    fi
}

# Render a BAR_WIDTH-cell gauge "[████▒▒▒▒]" — `filled` graded cells coloured by
# $2, the rest dim, brackets grey. Sets $REPLY. Fork-free (printf -v + glyph
# swap). Shared by the context and rate-limit segments so both look identical.
render_bar() {  # filled  grade-colour
    local filled=$1 grade=$2 fill empty
    [ "$filled" -lt 0 ] && filled=0
    [ "$filled" -gt "$BAR_WIDTH" ] && filled=$BAR_WIDTH
    printf -v fill  '%*s' "$filled"                   ''
    printf -v empty '%*s' "$(( BAR_WIDTH - filled ))" ''
    fill=${fill// /"$BAR_FILL"}
    empty=${empty// /"$BAR_EMPTY"}
    REPLY="${C_GREY}[${C_RESET}${grade}${fill}${C_RESET}${C_EMPTY}${empty}${C_RESET}${C_GREY}]${C_RESET}"
}

# Format a duration (seconds) compactly: 8580 -> "2h 23m", 2580 -> "43m",
# 7200 -> "2h", 533000 -> "6d 4h" (minutes dropped once days show). Drops any
# zero unit. Sets $REPLY.
fmt_remaining() {
    local d=$(( $1 / 86400 )) h=$(( ($1 % 86400) / 3600 )) m=$(( ($1 % 3600) / 60 ))
    if   [ "$d" -gt 0 ] && [ "$h" -gt 0 ]; then REPLY="${d}d ${h}h"
    elif [ "$d" -gt 0 ];                   then REPLY="${d}d"
    elif [ "$h" -gt 0 ] && [ "$m" -gt 0 ]; then REPLY="${h}h ${m}m"
    elif [ "$h" -gt 0 ];                   then REPLY="${h}h"
    else                                        REPLY="${m}m"
    fi
}

# Visible length of a string that carries literal \033[...m SGR codes (used for
# right-align measurement). Strips the codes with parameter expansion only.
vlen() {
    local s=$1 out=''
    while [[ $s == *'\033['* ]]; do
        out+=${s%%'\033['*}      # text before the next ESC[
        s=${s#*'\033['}          # drop up to and including ESC[
        s=${s#*m}                # drop the SGR params and closing m
    done
    out+=$s
    REPLY=${#out}
}

# ── Field extraction (single jq pass → tab-separated) ────────────────────────
# used_tokens prefers context_window.total_input_tokens (current context, input
# + cache, matches used_percentage); falls back to summing current_usage for
# older payloads. context_window_size is 1000000 on extended-context models.
IFS=$'\t' read -r model effort worktree cwd window used_tokens five_pct five_resets week_pct week_resets cache cache_ttl < <(
    echo "$input" | jq -r '
        [ (.model.display_name // ""),
          (.effort.level // "none"),
          (.workspace.git_worktree // "none"),
          (.workspace.current_dir // .cwd // ""),
          (.context_window.context_window_size // 200000),
          (.context_window.total_input_tokens
             // ((.context_window.current_usage.input_tokens // 0)
                + (.context_window.current_usage.cache_read_input_tokens // 0)
                + (.context_window.current_usage.cache_creation_input_tokens // 0))),
          (.rate_limits.five_hour.used_percentage // "none"),
          (.rate_limits.five_hour.resets_at // "none"),
          (.rate_limits.seven_day.used_percentage // "none"),
          (.rate_limits.seven_day.resets_at // "none"),
          (.prompt_cache | if . == null then "none" elif .warm | not then "cold"
                           else (.expires_at // "warm") end),
          (.prompt_cache.ttl // "none")
        ] | @tsv')

# Sanitise integers used in arithmetic.
case "$window"      in ''|*[!0-9]*) window=200000 ;; esac
case "$used_tokens" in ''|*[!0-9]*) used_tokens=0 ;; esac
[ "$window" -le 0 ] 2>/dev/null && window=200000

# effort, worktree and the rate-limit fields can be absent mid-row, and an empty
# value would be a bare consecutive tab — since tab is IFS whitespace, `read`
# would collapse it and shift every later field. jq therefore emits the sentinel
# "none" for an absent effort (unsupported model), worktree (main working tree)
# or rate-limit window; map them back to empty here so the render simply omits
# each segment.
[ "$effort"      = none ] && effort=""
[ "$worktree"    = none ] && worktree=""
[ "$five_pct"    = none ] && five_pct=""
[ "$five_resets" = none ] && five_resets=""
[ "$week_pct"    = none ] && week_pct=""
[ "$week_resets" = none ] && week_resets=""

printf -v now '%(%s)T' -1   # current epoch, fork-free

# ── Git context ──────────────────────────────────────────────────────────────
# One rev-parse yields the current toplevel (for the relative subpath below) plus
# the common git-dir. Inside a linked worktree the common-dir is the *main* repo's
# .git and comes back absolute, so its parent gives the repo name — letting line 2
# anchor to the repo, not the worktree's own directory.
git_root="" git_common=""
{ read -r git_root; read -r git_common; } < <(
    git -C "$cwd" --no-optional-locks rev-parse --show-toplevel --git-common-dir 2>/dev/null)
git_branch=""
[ -n "$git_root" ] && git_branch=$(git -C "$cwd" --no-optional-locks branch --show-current 2>/dev/null)

# Line-2 path: repo-anchored inside a git tree, else full path with ~ for $HOME.
#   /Users/kady/dotfiles/claude     (repo /Users/kady/dotfiles)  -> dotfiles/claude
#   /Users/kady/dotfiles                                          -> dotfiles
#   /Users/kady/dotfiles-wt/claude  (worktree of dotfiles)       -> dotfiles/claude
#   /Users/kady/Downloads/x         (no repo)                    -> ~/Downloads/x
if [ -n "$git_root" ]; then
    # Repo name = parent of the common .git when it resolved absolutely (worktree
    # case); else the toplevel basename (main tree — common-dir comes back relative
    # there, and git_root is already the repo root).
    case "$git_common" in
        /*) repo_name=${git_common%/*}; repo_name=${repo_name##*/} ;;
        *)  repo_name=${git_root##*/} ;;
    esac
    rel=${cwd#"$git_root"}; rel=${rel#/}
    [ -n "$rel" ] && cwd_display="${repo_name}/${rel}" || cwd_display="$repo_name"
else
    case "$cwd" in
        "$HOME")   cwd_display='~' ;;
        "$HOME"/*) cwd_display="~${cwd#"$HOME"}" ;;
        *)         cwd_display="$cwd" ;;
    esac
fi

# ── Context bar ──────────────────────────────────────────────────────────────
# Fill length is proportional to window usage; colour is graded by raw tokens.
pct_int=$(( used_tokens * 100 / window ))
filled=$(( (used_tokens * BAR_WIDTH + window / 2) / window ))

grade_color "$used_tokens" 100000 150000 200000; grade=$REPLY
render_bar "$filled" "$grade"; bar=$REPLY

fmt_tokens "$used_tokens"; used_fmt=$REPLY
fmt_tokens "$window";      win_fmt=$REPLY
bar_segment="${C_GREY}Context: ${C_RESET}${bar} ${C_DIM}${used_fmt}/${win_fmt} ${C_RESET}${grade}(${pct_int}%)${C_RESET}"

# ── Auto-compact threshold ───────────────────────────────────────────────────
# The auto-compact window — the token budget Claude Code allows before it
# compacts — is NOT in the statusline payload, so we read it ourselves. Precedence
# mirrors Claude Code: the session env override wins, else settings.json in
# user → project → local order (last non-empty wins, so local beats user). Left
# blank when unset (model-default window), which simply omits the segment.
autocompact=""
if [ -n "${CLAUDE_CODE_AUTO_COMPACT_WINDOW:-}" ]; then
    autocompact=$CLAUDE_CODE_AUTO_COMPACT_WINDOW
else
    for f in "$HOME/.claude/settings.json" \
             "$git_root/.claude/settings.json" \
             "$git_root/.claude/settings.local.json"; do
        [ -f "$f" ] || continue
        v=$(jq -r '.autoCompactWindow // empty' "$f" 2>/dev/null)
        [ -n "$v" ] && autocompact=$v
    done
fi
case "$autocompact" in ''|*[!0-9]*) autocompact="" ;; esac

# Segment reads "Compact: 300k (255k left)": the threshold, then tokens remaining
# before it fires, graded green→red by how much of the window is already spent.
compact_segment=""
if [ -n "$autocompact" ] && [ "$autocompact" -gt 0 ] 2>/dev/null; then
    fmt_tokens "$autocompact"; ac_fmt=$REPLY
    remain=$(( autocompact - used_tokens )); [ "$remain" -lt 0 ] && remain=0
    fmt_tokens "$remain"; remain_fmt=$REPLY
    ac_pct=$(( used_tokens * 100 / autocompact ))
    grade_color "$ac_pct" 60 80 95; ac_color=$REPLY
    compact_segment="${C_GREY}Compact: ${C_RESET}${C_DIM}${ac_fmt} ${C_RESET}${ac_color}(${remain_fmt} left)${C_RESET}"
fi

# ── Prompt-cache segment ─────────────────────────────────────────────────────
# "Cache: 5:36 PM" (eviction time, graded by TTL elapsed) or "Cache: cold"; jq
# folds prompt_cache into none | cold | warm | <expires_at epoch>. A clock, not a
# countdown: we only re-run on events, but Claude Code re-runs us at expiry.
cache_segment=""
case "$cache" in
    none) ;;
    cold) cache_segment="${C_GREY}Cache: ${C_RESET}${C_COLD}cold${C_RESET}" ;;
    *[!0-9]*) cache_segment="${C_GREY}Cache: ${C_RESET}${GRADE_GREEN}warm${C_RESET}" ;;
    *)
        [ "$cache_ttl" = 1h ] && ttl_s=3600 || ttl_s=300
        grade_color "$(( (ttl_s - cache + now) * 100 / ttl_s ))" 50 75 90
        printf -v cache_clock '%(%-I:%M %p)T' "$cache"
        cache_segment="${C_GREY}Cache: ${C_RESET}${REPLY}${cache_clock}${C_RESET}" ;;
esac

# ── Rate-limit segment (right-aligned on line 1) ─────────────────────────────
# Shows the 5-hour window ("Limit:"). When the payload has no 5-hour window but
# does have the weekly one — a plan with the 5-hour limit waived — it shows the
# weekly window instead ("Weekly:"). Claude Code also drops five_hour once its
# resets_at passes, so on other plans the weekly bar can appear in that idle gap
# until the next API response.
#
# Reuses render_bar: fill+colour track the quota %, graded at 50/75/90. Reads
# "Limit: [██▒▒…] 47% · 2h 13m left"; the "… left" tail is dropped once the
# window has reset (no time remaining).
limit_label="" limit_pct="" limit_resets=""
if [ -n "$five_pct" ]; then
    limit_label="Limit"  limit_pct=$five_pct limit_resets=$five_resets
elif [ -n "$week_pct" ]; then
    limit_label="Weekly" limit_pct=$week_pct limit_resets=$week_resets
fi

limit_remaining=""
if [ -n "$limit_resets" ]; then
    rem=$(( limit_resets - now ))
    [ "$rem" -gt 0 ] 2>/dev/null && { fmt_remaining "$rem"; limit_remaining=$REPLY; }
fi

limit_rendered=""
if [ -n "$limit_pct" ]; then
    limit_int=${limit_pct%%.*}
    grade_color "$limit_int" 50 75 90; limit_color=$REPLY                     # grade by truncated %
    render_bar "$(( (limit_int * BAR_WIDTH + 50) / 100 ))" "$limit_color"     # round % to a cell count
    limit_bar=$REPLY
    printf -v limit_disp '%.0f' "$limit_pct"                                  # display rounded %
    limit_rendered="${C_GREY}${limit_label}: ${C_RESET}${limit_bar} ${limit_color}${limit_disp}%${C_RESET}"
    [ -n "$limit_remaining" ] && limit_rendered+="${C_DIM} · ${limit_remaining} left${C_RESET}"
fi

# ── Assemble line 1: MODEL effort │ bar  ……  limit (right-aligned) ───────────
# Effort tier is an inline suffix on the model name, coloured by its own hot
# ladder. Absent (empty) on models that don't expose the effort parameter.
left1="${C_MODEL}${model}${C_RESET}"
if [ -n "$effort" ]; then
    effort_color "$effort"; left1="${left1} ${REPLY}${effort}${C_RESET}"
fi
left1="${left1}${sep}${bar_segment}"
[ -n "$compact_segment" ] && left1="${left1}${sep}${compact_segment}"
[ -n "$cache_segment" ]   && left1="${left1}${sep}${cache_segment}"

right1="$limit_rendered"

# Right-align the limit segment using the terminal width (queried via /dev/tty,
# since stdout is not a TTY here). Falls back to a single space when unknown.
pad=" "
if [ -n "$right1" ]; then
    width=$( { tput cols < /dev/tty; } 2>/dev/null )
    [ -z "$width" ] && width=$( { stty size < /dev/tty; } 2>/dev/null | awk '{print $2}')
    [ -z "$width" ] && width=${COLUMNS:-0}
    vlen "$left1"; lv=$REPLY
    vlen "$right1"; rv=$REPLY
    if [ "$width" -gt 0 ] 2>/dev/null; then
        padding=$(( width - MARGIN - lv - rv ))
        [ "$padding" -ge 1 ] && printf -v pad '%*s' "$padding" ''
    fi
fi

# ── Emit (line 1 + newline + line 2, no trailing newline) ────────────────────
if [ -n "$right1" ]; then
    printf '%b%s%b\n' "$left1" "$pad" "$right1"
else
    printf '%b\n' "$left1"
fi
line2="${C_CWD}${cwd_display}${C_RESET}"
[ -n "$git_branch" ] && line2="${line2}${sep}${C_BRANCH}${BRANCH_GLYPH} ${git_branch}${C_RESET}"
# Worktree follows the branch (grouped, no extra divider) when the cwd is inside a
# linked git worktree; starts its own segment if there's no branch (detached HEAD).
if [ -n "$worktree" ]; then
    [ -n "$git_branch" ] && wt_lead=" " || wt_lead="$sep"
    line2="${line2}${wt_lead}${C_WORKTREE}${WT_GLYPH} ${worktree}${C_RESET}"
fi
printf '%b' "$line2"
