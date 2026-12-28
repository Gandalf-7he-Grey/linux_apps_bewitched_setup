#!/bin/bash
# Installs a set of apps and tools while a picture of an old wizard is shown on screen. Apps that are
# already installed are skipped, every step that fails is tried a second time, failures are
# logged to error_log.txt and everything is summarized at the end.
VERSION="4.1.0"
echo -e "\e[91mlinux_apps_setup_wizard_v${VERSION}\e[0m"

# ----------------------------------------------------------------------------
# The apps you can choose from
# ----------------------------------------------------------------------------
# One line per app, in the order they are installed:   name | what the menu calls it | short description
# "name" is what --include and --exclude take. Every app needs an install function called app_<name>
# further down in this file (a "-" in the name becomes "_": claude-code -> app_claude_code).
APP_TABLE='
update|System update and upgrade|apt update + apt upgrade
chrome|Google Chrome|web browser
brave|Brave Browser|web browser (Brave apt repo)
tor|Tor Browser|Tor and the Tor Browser launcher
discord|Discord|chat
telegram|Telegram Desktop|messenger (apt, or downloaded)
obsidian|Obsidian|Markdown notes
sublime|Sublime Text|text editor
terminator|Terminator|terminal with split panes
libreoffice|LibreOffice|office suite
flameshot|Flameshot|screenshot tool
rockyou|rockyou.txt|unpacks the rockyou wordlist
seclists|SecLists|wordlists for security testing
go|Go|the Go language
assetfinder|assetfinder|subdomain finder (needs Go)
qbittorrent|qBittorrent|torrent client
yandex|Yandex Browser|web browser
claude-desktop|Claude Desktop|desktop app from Anthropic
claude-code|Claude Code|coding agent from Anthropic (CLI)
ecc|ECC plugin for Claude Code|ECC plugin (needs Claude Code)
'

APP_IDS=()                    # the names, in install order
declare -A APP_NAME APP_INFO  # name -> menu name / short description
while IFS='|' read -r app_id app_name app_info; do
    [[ -n $app_id ]] || continue
    APP_IDS+=("$app_id")
    APP_NAME[$app_id]=$app_name
    APP_INFO[$app_id]=$app_info
done <<< "$APP_TABLE"
unset app_id app_name app_info

print_app_list() {
    local id
    printf 'App names for --include and --exclude:\n'
    for id in "${APP_IDS[@]}"; do
        printf '  %-15s %-27s %s\n' "$id" "${APP_NAME[$id]}" "${APP_INFO[$id]}"
    done
}

usage() {
    cat <<'EOF'
Usage: sudo bash linux_apps_setup_wizard.sh [options]

With no options a menu opens (up/down arrows to move, Enter to tick a box) where you choose
what to install. When there is no terminal to show a menu in, everything is installed.

What to install:
  --include LIST   install only these apps (LIST: app names separated by commas)
  --exclude LIST   install everything except these apps
  --all            install everything, without opening the menu
  --list           show the app names and exit
  --dry-run        show what would be installed and exit (nothing is installed)

  --include and --exclude can be repeated and combined: --include picks the apps,
  then --exclude takes some of them out again.

Other options:
  --no-animation   plain text output: no animation and no progress bar
  --no-game        a still picture instead of the game while installing
  --demo           play the animation with fake tasks (nothing is installed)
  -h, --help       show this help

Examples:
  sudo bash linux_apps_setup_wizard.sh --include chrome,brave,tor
  sudo bash linux_apps_setup_wizard.sh --exclude discord,telegram,yandex
  sudo bash linux_apps_setup_wizard.sh --all --exclude update

EOF
    print_app_list
}

INCLUDE_IDS=(); EXCLUDE_IDS=()
INCLUDE_GIVEN=0; EXCLUDE_GIVEN=0

# add_names --include|--exclude "chrome, brave"   (adds the names to the include or the exclude list)
add_names() {
    local option="$1" item id found=0
    local -a items
    IFS=',' read -ra items <<< "$2"
    for item in "${items[@]}"; do
        id="${item//[[:space:]]/}"
        id="${id,,}"
        id="${id//_/-}"
        [[ -n $id ]] || continue
        if [[ -z ${APP_NAME[$id]:-} ]]; then
            echo "Unknown app name \"$item\" for $option. Run with --list to see the names." >&2
            return 1
        fi
        found=1
        if [[ $option == --include ]]; then INCLUDE_IDS+=("$id"); else EXCLUDE_IDS+=("$id"); fi
    done
    if (( ! found )); then
        echo "$option needs at least one app name. Run with --list to see the names." >&2
        return 1
    fi
    if [[ $option == --include ]]; then INCLUDE_GIVEN=1; else EXCLUDE_GIVEN=1; fi
}

DEMO=0; DRY_RUN=0; ASSUME_ALL=0; NO_GAME=0
while (( $# )); do
    case "$1" in
        --no-animation) NO_ANIMATION=1 ;;
        --demo)         DEMO=1 ;;
        --no-game)      NO_GAME=1 ;;
        --dry-run)      DRY_RUN=1 ;;
        --all)          ASSUME_ALL=1 ;;
        --list)         print_app_list; exit 0 ;;
        --include|--exclude)
            if (( $# < 2 )) || [[ $2 == -* ]]; then
                echo "$1 needs a list of app names, like: $1 chrome,brave" >&2
                exit 2
            fi
            add_names "$1" "$2" || exit 2
            shift ;;
        --include=*|--exclude=*) add_names "${1%%=*}" "${1#*=}" || exit 2 ;;
        -h|--help)      usage; exit 0 ;;
        *)              echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done
if (( ASSUME_ALL && INCLUDE_GIVEN )); then
    echo "--all and --include cannot be used together (--all installs everything, --include only the named apps)." >&2
    exit 2
fi

# A failure anywhere inside a pipeline counts as a failure of the whole pipeline
set -o pipefail

# ----------------------------------------------------------------------------
# Settings
# ----------------------------------------------------------------------------
ERROR_LOG="error_log.txt"               # collects every failure (appended on each run)
MAX_ATTEMPTS=2                          # each step runs once and, if it fails, once more
RETRY_DELAY="${RETRY_DELAY:-5}"         # seconds to wait before the second attempt
WGET_OPTS=(-nv --timeout=30 --tries=3)  # show errors, don't hang on a stalled download
OUTPUT_LOG="${OUTPUT_LOG:-setup_output.log}"  # everything the commands print (kept while the animation is on)
(( DEMO || DRY_RUN )) && { ERROR_LOG=/dev/null; OUTPUT_LOG=/dev/null; }
ROCKYOU_GZ="${ROCKYOU_GZ:-/usr/share/wordlists/rockyou.txt.gz}"
SECLISTS_DIR="${SECLISTS_DIR:-/usr/share/seclists}"
BRAVE_KEYRING="/usr/share/keyrings/brave-browser-archive-keyring.gpg"
ANTHROPIC_KEY_FPR="31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE"  # fingerprint Anthropic publishes for its apt signing key
CLAUDE_DESKTOP_KEYRING="/usr/share/keyrings/claude-desktop-archive-keyring.asc"
CLAUDE_CODE_KEYRING="/usr/share/keyrings/claude-code-archive-keyring.asc"
# ECC = everything-claude-code (github.com/affaan-m/everything-claude-code redirects to this repository)
ECC_MARKETPLACE_URL="${ECC_MARKETPLACE_URL:-https://github.com/affaan-m/ECC}"
ECC_PLUGIN="ecc@ecc"                    # <plugin>@<marketplace>, as named by the ECC marketplace

FAILED_STEPS=()      # steps that failed on every attempt
RECOVERED_STEPS=()   # steps that failed once but worked on the second attempt
SKIPPED_APPS=()      # apps that were already installed
CURRENT_STEP=""      # step that is running right now
INTERRUPTED=0

# ----------------------------------------------------------------------------
# Logging
# ----------------------------------------------------------------------------

# Append a timestamped line to the error log
write_log() {
    local level="$1"
    shift
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $level: $*" >> "$ERROR_LOG"
}

# Function to log errors in red and keep them in the error log
log_error() {
    local error_message="$1"
    printf '\e[91m%s\e[0m\n' "$error_message"  # Print in red
    write_log ERROR "$error_message"
}

# Function to log messages in green
log_success() {
    local success_message="$1"
    printf '\e[32m%s\e[0m\n' "$success_message"  # Print in green
}

# Function to log messages in yellow
log_warning() {
    local warning_message="$1"
    printf '\e[93m%s\e[0m\n' "$warning_message"  # Print in yellow
}

# Create a log file to collect errors
if ! touch "$ERROR_LOG" 2>/dev/null; then
    log_warning "Cannot write to $ERROR_LOG, errors will only be shown on screen."
    ERROR_LOG=/dev/null
fi
write_log INFO "---- linux_apps_setup_wizard v$VERSION started ----"

# ----------------------------------------------------------------------------
# Retry logic
# ----------------------------------------------------------------------------

# apt and dpkg run through these two. While the animation is on they must not open
# full-screen dialogs or draw their own progress bar, because that would wreck the screen.
APT_ENV=()
APT_FLAGS=()
DPKG_FLAGS=()
sudo_apt()  { sudo "${APT_ENV[@]}" apt "${APT_FLAGS[@]}" "$@"; }
sudo_dpkg() { sudo "${APT_ENV[@]}" dpkg "${DPKG_FLAGS[@]}" "$@"; }

# Recovery action that runs before a failed package step is tried again
fix_broken_deps() {
    log_warning "Fixing broken dependencies..."
    sudo_dpkg --configure -a
    sudo_apt --fix-broken install -y
}

# run_step [-r recovery_function] "Description" command [args...]
#   Runs the command. If it fails, the recovery function (if given) runs, the
#   script waits RETRY_DELAY seconds and the command is tried one more time.
#   Returns 0 on success and 1 if every attempt failed. A failure is logged but
#   never stops the script, so the next steps still run.
run_step() {
    local recovery=""
    if [[ "$1" == "-r" ]]; then
        recovery="$2"
        shift 2
    fi
    local description="$1"
    shift

    local attempt rc=0
    CURRENT_STEP="$description"
    for (( attempt = 1; attempt <= MAX_ATTEMPTS; attempt++ )); do
        if (( attempt == 1 )); then
            log_warning "$description..."
        else
            log_warning "$description (attempt $attempt of $MAX_ATTEMPTS)..."
        fi

        "$@"
        rc=$?

        if (( rc == 0 )); then
            if (( attempt > 1 )); then
                RECOVERED_STEPS+=("$description")
            fi
            log_success "$description: done!"
            CURRENT_STEP=""
            return 0
        fi

        write_log WARN "$description failed with exit code $rc (attempt $attempt of $MAX_ATTEMPTS): $*"
        if (( attempt < MAX_ATTEMPTS )); then
            log_warning "$description failed (exit code $rc), trying again in $RETRY_DELAY seconds..."
            if [[ -n "$recovery" ]] && ! "$recovery"; then
                write_log WARN "Recovery action $recovery for \"$description\" also failed"
            fi
            sleep "$RETRY_DELAY"
        fi
    done

    FAILED_STEPS+=("$description")
    log_error "$description FAILED after $MAX_ATTEMPTS attempts (exit code $rc): $*"
    CURRENT_STEP=""
    return 1
}

# apt_install "Name" package...
apt_install() {
    local name="$1"
    shift
    run_step -r fix_broken_deps "Installing $name" sudo_apt install -y "$@"
}

# download_file "Name" url output_file
download_file() {
    local name="$1" url="$2" output="$3"
    if ! run_step "Downloading $name" wget "${WGET_OPTS[@]}" "$url" -O "$output"; then
        rm -f "$output"  # don't leave a partial download behind
        return 1
    fi
}

# install_deb_from_url "Name" url file.deb [cleanup]
#   Downloads a .deb package and installs it. The install is skipped if the
#   download failed. Pass "cleanup" to delete the package after a successful install.
install_deb_from_url() {
    local name="$1" url="$2" file="$3" cleanup="$4"

    if ! download_file "$name" "$url" "$file"; then
        log_warning "Skipping the installation of $name because the download failed."
        return 1
    fi

    run_step -r fix_broken_deps "Installing $name" sudo_dpkg --install "$file" || return 1

    if [[ "$cleanup" == "cleanup" ]]; then
        log_warning "Deleting downloaded $name package..."
        rm -f "$file"
    fi
}

# ----------------------------------------------------------------------------
# Skipping apps that are already installed
# ----------------------------------------------------------------------------

# True if the apt package is installed (not just removed with its config left behind)
package_installed() {
    [[ "$(dpkg-query -W -f='${db:Status-Status}\n' "$1" 2>/dev/null)" == "installed" ]]
}

# is_installed name...
#   True if any of the names is an installed apt package or a command on the PATH.
#   A name that starts with / is a file or directory that has to exist instead.
is_installed() {
    local item
    for item in "$@"; do
        if [[ "$item" == /* ]]; then
            [[ -e "$item" ]] && return 0
        elif package_installed "$item" || command -v "$item" > /dev/null 2>&1; then
            return 0
        fi
    done
    return 1
}

# mark_skipped "App name"
#   Says that the app is already installed and remembers it for the summary.
mark_skipped() {
    log_warning "$1 is already installed, skipping."
    write_log INFO "Skipped $1: already installed"
    SKIPPED_APPS+=("$1")
}

# skip_if_installed "App name" name...
#   Succeeds (after saying so) when the app is already installed, so its download
#   and install steps can be skipped:   skip_if_installed "App" name... || install_app
skip_if_installed() {
    local app="$1"
    shift
    is_installed "$@" || return 1
    mark_skipped "$app"
    return 0
}

# Directory where "go install" puts the programs it builds
go_bin_dir() {
    local dir
    dir="$(go env GOBIN 2>/dev/null)"
    if [[ -z "$dir" ]]; then
        dir="$(go env GOPATH 2>/dev/null)"
        dir="${dir:+${dir%%:*}/bin}"
    fi
    echo "$dir"
}

# ----------------------------------------------------------------------------
# THE ANIMATION - nothing in here installs anything, you can skip reading this part
# ----------------------------------------------------------------------------
# Animation: a picture of the old wizard on the right half of the screen (one of several, a different one
# every run), the output of the commands on the left half and a progress bar on the last line that shows how
# much is done.
#
# How it works: a background process draws the picture and keeps the progress bar up to date. Each thing it
# draws is ONE write that saves the cursor, draws and restores the cursor, so it can never scramble the text
# the commands print at the same time. The pictures were made beforehand from photos (tools/render_wizard_art.py)
# and are stored further down in this file (WIZARD ART), compressed. Every character shows two pixels (a half
# block), so a terminal with true colour or 256 colours shows them like small photos.
# ----------------------------------------------------------------------------
ESC=$'\e'
UI_ACTIVE=0          # 1 while the animated screen is on
UI_DIR=""            # temp dir shared with the animation process
ANIM_PID=""
TEE_PID=""
TICK="${TICK:-0.15}" # seconds between two screen updates (progress bar, window size)
TASK_NUM=0           # which task is running (for the progress bar)
TOTAL_TASKS=0
LAYOUT=plain         # side: output on the left, picture on the right / plain: no picture, only the output and the bar
ART_NAME=none        # which picture in which size is on screen (picture:stored size:columns), none = no picture
ART_LOADED=""        # the picture that is loaded in ART_ROWS
ART_IMG=0            # which picture this run shows (see ui_pick_picture)
ART_PICKED=0         # 1 once it has been chosen
ART_STATE_DIR="${ART_STATE_DIR:-${HOME:-/nonexistent}/.cache/linux_apps_setup_wizard}"   # remembers the picture of the last run
ART_MIN_LEFT=34      # narrowest output panel that still reads well
GAME_ON=0            # 1 while the game has the right side of the screen
GAME_PID=""; GAME_STTY=""; GAME_GEN=0
PANEL_POLL="${PANEL_POLL:-0.1}"    # seconds the output panel waits for new text before it looks at the layout again

# One letter per colour of the picture's palette (the same 64 letters the renderer uses)
ART_ALPHABET=ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/

# Can this terminal show the picture? It needs UTF-8 (for the output panel) and 256 colours.
ui_art_ok() {
    case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
        *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) ;;
        *) return 1 ;;
    esac
    [[ $TERM == *256color* || $COLORTERM == truecolor || $COLORTERM == 24bit ]]
}

# Choose the picture of this run: a random one, but never the one of the last run (that one is kept in a small file)
ui_pick_picture() {
    local n=${#WIZARD_ART_NAMES[@]} last=-1 file=$ART_STATE_DIR/last_picture seed=${EPOCHREALTIME//[!0-9]/}
    RANDOM=$(( $$ ^ ${seed:-0} ))                       # a new start for the random numbers every run
    if [[ -f $file && ! -L $file ]]; then { read -r last < "$file"; } 2> /dev/null; fi
    [[ $last =~ ^[0-9]+$ ]] || last=-1
    if (( last >= 0 && last < n && n > 1 )); then
        ART_IMG=$(( (last + 1 + RANDOM % (n - 1)) % n ))
    else
        ART_IMG=$(( RANDOM % n ))
    fi
    ART_PICKED=1
    if [[ ! -L $file && ! -L $ART_STATE_DIR ]]; then
        { mkdir -p "$ART_STATE_DIR" && printf '%s\n' "$ART_IMG" > "$file"; } 2> /dev/null || true
    fi
}

# Big enough for the side-by-side layout (output on the left, the picture on the right)?
# (The output panel cuts text by characters, so bash itself must be in a UTF-8 locale, not only the terminal.)
ui_side_fits() {
    local glyph="│"
    ui_art_ok && (( ${#glyph} == 1 )) && ui_side_pick
}

# The biggest square picture that fits in the right half of the screen (a character is as high as two pixels)
#   ->  ART_NAME ART_W ART_H (none: nothing fits; the exit status says so too)
ui_side_pick() {
    local n
    ART_NAME=none
    (( C / 2 - 1 >= ART_MIN_LEFT )) || return 1
    n=$(( C - C / 2 ))                                  # width of the right half
    (( n > 2 * (L - 1) )) && n=$(( 2 * (L - 1) ))       # height of the screen (without the bar) in pixels
    (( n > WIZARD_ART_SIZES[-1] )) && n=${WIZARD_ART_SIZES[-1]}
    n=$(( n - n % 2 ))
    (( n >= 24 )) || return 1
    ui_art_set "$n"
}

# The picture of this run, <n> pixels wide, made from the smallest stored size that is not smaller
ui_art_set() {
    local n=$1 s
    for s in "${WIZARD_ART_SIZES[@]}"; do (( s >= n )) && break; done
    ART_NAME=$ART_IMG:$s:$n; ART_W=$n; ART_H=$(( n / 2 ))
}

# Decode the picture (decompress, scale it down to the size that fits, make one string per terminal row)  ->  ART_ROWS ART_N
# Every character is an upper half block: the text colour is the upper pixel, the background colour the lower one.
ui_load_art() {
    local -a lines fg bg sxs
    local -A idx=()
    local img src n i x r pr pg pb pn top bot t b key last row palette cols rows frames truecolor=0
    [[ $ART_LOADED == "$ART_NAME" ]] && return 0
    ART_ROWS=(); ART_LOADED=""
    IFS=: read -r img src n <<< "$ART_NAME"
    mapfile -t lines < <(wizard_art_data "$img" "$src" | base64 -d 2> /dev/null | gzip -dc 2> /dev/null)
    read -r cols rows frames palette <<< "${lines[0]}"
    [[ $cols =~ ^[0-9]+$ && $palette =~ ^[0-9]+$ && $n =~ ^[0-9]+$ ]] || return 1
    (( cols == src && n <= src && palette <= ${#ART_ALPHABET} && ${#lines[@]} == 1 + palette + src )) || return 1
    [[ $COLORTERM == truecolor || $COLORTERM == 24bit ]] && truecolor=1
    for (( i = 0; i < palette; i++ )); do
        read -r pr pg pb pn <<< "${lines[1 + i]}"
        idx[${ART_ALPHABET:i:1}]=$i
        if (( truecolor )); then fg[i]="38;2;$pr;$pg;$pb"; bg[i]="48;2;$pr;$pg;$pb"
        else fg[i]="38;5;$pn"; bg[i]="48;5;$pn"; fi
    done
    for (( x = 0; x < n; x++ )); do sxs[x]=$(( x * src / n )); done      # the nearest pixel of the stored picture
    for (( r = 0; r < n / 2; r++ )); do
        top=${lines[1 + palette + 2 * r * src / n]}; bot=${lines[1 + palette + (2 * r + 1) * src / n]}
        row=""; last=""
        for (( x = 0; x < n; x++ )); do
            t=${idx[${top:sxs[x]:1}]}; b=${idx[${bot:sxs[x]:1}]}
            key="$t;$b"
            if [[ $key != "$last" ]]; then row+=$'\e['${fg[t]}';'${bg[b]}m; last=$key; fi
            row+="▀"
        done
        ART_ROWS[r]=$row$'\e[0m'
    done
    ART_W=$n; ART_H=$(( n / 2 )); ART_N=1
    ART_LOADED=$ART_NAME
}

ui_layout() {
    if [[ $LAYOUT == side ]]; then ui_layout_side; else ui_layout_plain; fi
}

# Plain: no picture, the output scrolls in the whole screen above the progress bar.
ui_layout_plain() {
    ART_NAME=none
    REGION_TOP=1; REGION_BOT=$(( L - 1 ))
}

# Side by side: the output panel on the left, a thin divider, the picture or the game on the right.
ui_layout_side() {
    if ui_side_pick && ui_load_art; then
        LP_W=$(( C / 2 - 1 ))
        if (( NO_GAME == 0 && (EUID == 0 || DEMO) )); then      # the game gets three fifths of the width
            LP_W=$(( C * 2 / 5 > ART_MIN_LEFT ? C * 2 / 5 : ART_MIN_LEFT ))
        fi
        RP_COL=$(( LP_W + 2 )); RP_W=$(( C - LP_W - 1 ))
        ART_ROW0=$(( 1 + (L - 1 - ART_H) / 2 )); ART_COL0=$(( RP_COL + (RP_W - ART_W) / 2 ))
    else                                                # too small for the picture: only the output, over the whole width
        ART_NAME=none
        LP_W=$C; RP_COL=$(( C + 1 )); RP_W=0
    fi
    PANEL_COL=1; PANEL_ROW=2; PANEL_W=$LP_W; PANEL_H=$(( L - 2 ))   # output rows 2 .. L-1 (row 1 = title, row L = progress bar)
}

# A title line of the given width: dashes, the name and version in the middle  ->  REPLY
ui_header_line() {
    local w=$1 title=" linux_apps_setup_wizard v$VERSION " l r dl dr
    if (( w < ${#title} + 4 )); then title=${title:0:w}; l=0; r=0
    else l=$(( (w - ${#title}) / 2 )); r=$(( w - ${#title} - l )); fi
    printf -v dl '%*s' "$l" ''; printf -v dr '%*s' "$r" ''
    REPLY=$'\e[90m'${dl// /-}$'\e[97m'$title$'\e[90m'${dr// /-}$'\e[0m'
}

# Tell the output panel where it lives (a new generation number makes it redraw)
ui_publish_layout() {
    printf '%s %s %s %s %s .\n' "$LAYOUT_GEN" "$PANEL_COL" "$PANEL_ROW" "$PANEL_W" "$PANEL_H" > "$UI_DIR/layout"
}

# Load the picture that fits (see ui_layout) and the title line
ui_load_scene() {
    HEADER_LINE=""; ART_LAST=-1                         # -1: nothing of the picture is on screen yet
    if [[ $LAYOUT == side ]]; then ui_header_line "$LP_W"; HEADER_LINE=$REPLY; fi
}

# Everything we draw goes out in small self-contained pieces: save cursor ... draw ... restore cursor
UI_BUF=""
ui_begin() { UI_BUF=$'\e7\e[0m'; }
ui_add()   {
    if (( ${#UI_BUF} + ${#1} > 700 && ${#UI_BUF} > 6 )); then printf '%s\e8' "$UI_BUF" >&4; UI_BUF=$'\e7\e[0m'; fi
    UI_BUF+=$1
}
ui_end()   { printf '%s\e8' "$UI_BUF" >&4; UI_BUF=""; }

# The progress bar on the last line
UI_LAST_BAR=""
ui_draw_bar() {
    local done=$BAR_DONE total=$BAR_TOTAL label=$BAR_LABEL pct bw fill i left="" right mid avail line el
    if IFS='|' read -r done total label 2> /dev/null < "$UI_DIR/state" && [[ -n $total ]]; then
        BAR_DONE=$done; BAR_TOTAL=$total; BAR_LABEL=$label
    else
        done=$BAR_DONE; total=$BAR_TOTAL; label=$BAR_LABEL
    fi
    (( total > 0 )) && pct=$(( done * 100 / total )) || pct=0
    (( pct > 100 )) && pct=100
    bw=$(( C / 3 )); (( bw < 10 )) && bw=10; (( bw > 40 )) && bw=40
    fill=$(( pct * bw / 100 ))
    el=$(( SECONDS - UI_START ))
    [[ -f $UI_DIR/elapsed ]] && el=$(< "$UI_DIR/elapsed")
    printf -v right ' %02d:%02d ' $(( el / 60 )) $(( el % 60 ))
    printf -v left ' %3d%% [' "$pct"
    mid="] $done/$total  "
    avail=$(( C - 1 - ${#left} - bw - ${#mid} - ${#right} ))
    (( avail < 0 )) && avail=0
    label=${label:0:avail}
    printf -v line '%-*s' "$avail" "$label"
    local filled="" empty=""
    for (( i = 0; i < bw; i++ )); do
        if (( i < fill )); then filled+="#"; else empty+="-"; fi
    done
    line=$'\e[1;97m'$left$'\e[0m\e[92m'$filled$'\e[90m'$empty$'\e[0m\e[37m'$mid$'\e[93m'$line$'\e[96m'$right$'\e[0m'
    if [[ $line != "$UI_LAST_BAR" || $1 == force ]]; then
        UI_LAST_BAR=$line
        printf '\e7\e[%d;1H%s\e8' "$L" "$line" >&4
    fi
}

# Draw the parts that do not move, and set the scroll region (plain layout)
ui_draw_static() {
    [[ $LAYOUT == side ]] && { ui_draw_static_side "$1"; return; }
    printf '\e[0m\e[r\e[2J\e[?25l' >&4
    ui_draw_bar force
    printf '\e[%d;%dr\e[%d;1H' "$REGION_TOP" "$REGION_BOT" "$REGION_TOP" >&4   # output scrolls in here
}

# Side by side: title, divider, a clean right half, the progress bar. "full" clears the whole screen first (only at the start;
# when the window is resized the output panel and this process each redraw their own part, so nothing is cleared that the
# other one has just drawn). The picture itself is drawn by ui_tick.
ui_draw_static_side() {
    local mode=$1 i row
    [[ $mode == full ]] && printf '\e[0m\e[r\e[2J\e[?25l' >&4
    ui_begin
    ui_add "${ESC}[1;1H${HEADER_LINE}"
    if [[ $ART_NAME != none ]]; then
        printf -v row '%*s' "$RP_W" ''
        for (( i = 1; i < L; i++ )); do                 # the divider, and a clean right half for the picture
            ui_add "${ESC}[${i};$(( LP_W + 1 ))H${ESC}[90m│${ESC}[0m${row}"
        done
    fi
    ui_end
    ui_draw_bar force
    printf '\e[1;1H' >&4      # the real cursor waits in the corner: a stray prompt (sudo) lands there and can never scroll the screen
}

# One screen update: draws the picture once (a screen update that finds it on screen does nothing) Only the rows that differ from the last picture are drawn.
ui_tick() {
    local f r prev=$ART_LAST row
    (( GAME_ON )) && return 0                           # the game draws in that place itself
    [[ $ART_NAME == none ]] && return 0
    f=$(( $1 % ART_N ))
    (( f == prev )) && return 0
    ART_LAST=$f
    ui_begin
    for (( r = 0; r < ART_H; r++ )); do
        row=${ART_ROWS[f * ART_H + r]}
        if (( prev >= 0 )) && [[ $row == "${ART_ROWS[prev * ART_H + r]}" ]]; then continue; fi
        ui_add "${ESC}[$(( ART_ROW0 + r ));${ART_COL0}H${row}"
    done
    ui_end
}

# ---- the output panel of the side-by-side layout ----
# A terminal can only scroll whole rows, never just the left columns. So in this layout everything the commands print
# comes through a pipe to THIS process: it saves it in the log, cuts it into lines, wraps them to the panel width and
# draws them itself. (Without the picture the terminal scrolls the output itself and "tee" only copies it to the log.)

# Keep the text and the colours of a line, drop every other control sequence and control character, turn tabs into spaces  ->  REPLY
# [[ text =~ pattern ]] with byte ranges like [@-~], which some languages (en_US) reject as invalid
ui_match() { local LC_ALL=C; [[ $1 =~ $2 ]]; }

ui_panel_clean() {
    local s=$1 out="" pre n vis=0 spaces seq
    local re_csi=$'^\e\\[[0-?]*[ -/]*[@-~]' re_sgr=$'^\e\\[[0-9;]*m$' re_cut=$'^\e\\[[0-?]*[ -/]*$'
    local re_osc=$'^\e\\][^\a\e]*(\a|\e\\\\)' re_cs=$'^\e[()*+][0-9A-Za-z]'
    case $s in
        *[[:cntrl:]]*) ;;
        *) REPLY=$s; return ;;                          # plain text: nothing to do
    esac
    while [[ -n $s ]]; do
        pre=${s%%[[:cntrl:]]*}                          # the text up to the next control character
        if [[ -n $pre ]]; then out+=$pre; vis=$(( vis + ${#pre} )); s=${s:${#pre}}; continue; fi
        case ${s:0:1} in
            $'\e')
                if ui_match "$s" "$re_csi"; then
                    seq=${BASH_REMATCH[0]}
                    [[ $seq =~ $re_sgr ]] && out+=$seq  # colours stay, cursor movement and the like goes
                    s=${s:${#seq}}
                elif ui_match "$s" "$re_osc" || ui_match "$s" "$re_cs"; then
                    s=${s:${#BASH_REMATCH[0]}}
                elif ui_match "$s" "$re_cut"; then
                    s=""                                # a sequence that is cut off: the rest of it comes with the next text
                else
                    s=${s:2}                            # ESC plus one character (save cursor, keypad mode, ...)
                fi ;;
            $'\t')
                n=$(( 8 - vis % 8 )); printf -v spaces '%*s' "$n" ''
                out+=$spaces; vis=$(( vis + n )); s=${s:1} ;;
            *) s=${s:1} ;;                              # any other control character (bell, backspace, ...): dropped
        esac
    done
    REPLY=$out
}

# Cut a line (text and colours only) into rows of at most PW characters  ->  appended to the two arrays named in $1 and $2
ui_panel_wrap_into() {
    local -n _rows=$1 _lens=$2
    local line=$3 w=$PW rest cur="" curlen=0 active="" text code hascode space
    local re=$'^([^\e]*)\e\\[([0-9;]*)m'
    (( w < 1 )) && w=1
    if [[ $line != *$'\e'* ]]; then                     # plain text (the usual case)
        while (( ${#line} > w )); do _rows+=("${line:0:w}"); _lens+=("$w"); line=${line:w}; done
        _rows+=("$line"); _lens+=("${#line}")
        return
    fi
    rest=$line
    while [[ -n $rest ]]; do
        if [[ $rest =~ $re ]]; then
            text=${BASH_REMATCH[1]}; code=${BASH_REMATCH[2]}; hascode=1
            rest=${rest:${#BASH_REMATCH[0]}}
        else
            text=$rest; code=""; hascode=0; rest=""
        fi
        while [[ -n $text ]]; do
            space=$(( w - curlen ))
            if (( space <= 0 )); then                   # the row is full: start the next one with the colour still on
                _rows+=("$cur"$'\e[0m'); _lens+=("$curlen"); cur=$active; curlen=0; space=$w
            fi
            if (( ${#text} <= space )); then
                cur+=$text; curlen=$(( curlen + ${#text} )); text=""
            else
                cur+=${text:0:space}; curlen=$(( curlen + space )); text=${text:space}
            fi
        done
        if (( hascode )); then
            cur+=$'\e['$code'm'
            if [[ -z $code || $code == 0 || $code == 00 ]]; then active=""
            elif [[ $code == 0\;* ]]; then active=$'\e['${code#0;}'m'
            else active+=$'\e['$code'm'; fi
        fi
    done
    _rows+=("$cur"$'\e[0m'); _lens+=("$curlen")
}

# Add a finished line to the history and to the wrapped rows
ui_panel_wrap() {
    ui_panel_wrap_into ROWS ROWLEN "$1"
    if (( ${#ROWS[@]} > 800 )); then ROWS=("${ROWS[@]:300}"); ROWLEN=("${ROWLEN[@]:300}"); fi
}
ui_panel_line() {
    local line=$1
    while [[ $line == *$'\r' ]]; do line=${line%$'\r'}; done   # CRLF line ends
    [[ $line == *$'\r'* ]] && line=${line##*$'\r'}      # progress output rewrites its line: the last version counts
    ui_panel_clean "$line"
    HIST+=("$REPLY")
    if (( ${#HIST[@]} > 1500 )); then HIST=("${HIST[@]:500}"); fi
    ui_panel_wrap "$REPLY"
}

# New text from the commands: finished lines go to the history, an unfinished one (a prompt, a progress bar) is shown live
ui_panel_feed() {
    local data="$PARTIAL$1" line
    while [[ $data == *$'\n'* ]]; do
        line=${data%%$'\n'*}
        data=${data#*$'\n'}
        ui_panel_line "$line"
    done
    if (( ${#data} > 4000 )); then ui_panel_line "$data"; data=""; fi    # a line that never ends: show what there is
    PARTIAL=$data
    DIRTY=1
}

# Draw the last PH rows (only the rows that changed since the last time)
ui_panel_draw() {
    local -a prow=() plen=()
    local nr=${#ROWS[@]} np total first i r txt len pad out part
    DIRTY=0
    if [[ -n $PARTIAL ]]; then
        part=$PARTIAL
        while [[ $part == *$'\r' ]]; do part=${part%$'\r'}; done       # progress output: show its newest version
        part=${part##*$'\r'}
        ui_panel_clean "$part"; ui_panel_wrap_into prow plen "$REPLY"
    fi
    np=${#prow[@]}; total=$(( nr + np ))
    first=$(( total > PH ? total - PH : 0 ))
    ui_begin
    for (( i = 0; i < PH; i++ )); do
        r=$(( first + i ))
        if   (( r < nr ));    then txt=${ROWS[r]};          len=${ROWLEN[r]}
        elif (( r < total )); then txt=${prow[r - nr]};     len=${plen[r - nr]}
        else                       txt="";                  len=0; fi
        pad=$(( PW - len )); (( pad < 0 )) && pad=0
        printf -v out '%s\e[0m%*s' "$txt" "$pad" ''
        if [[ $out != "${SHOWN[i]}" ]]; then
            SHOWN[i]=$out
            ui_add "${ESC}[$(( PROW + i ));${PCOL}H${out}"
        fi
    done
    ui_end
}

# Follow the layout the animation process publishes (it changes when the window is resized)
# (No "read" here on purpose: after a "read -t" has timed out in the middle of a chunk, bash keeps the rest of that
# chunk in an internal buffer, and the next "read" or "mapfile" - whatever file it is told to read - would swallow it.)
ui_panel_relayout() {
    local lay line g c r w h
    local re='^([0-9]+) ([0-9]+) ([0-9]+) ([0-9]+) ([0-9]+) \.$'
    lay=$(< "$UI_DIR/layout") 2> /dev/null || return 0
    [[ $lay =~ $re ]] || return 0
    g=${BASH_REMATCH[1]}; c=${BASH_REMATCH[2]}; r=${BASH_REMATCH[3]}; w=${BASH_REMATCH[4]}; h=${BASH_REMATCH[5]}
    [[ $g != "$LGEN" ]] || return 0
    LGEN=$g; PCOL=$c; PROW=$r; PW=$w; PH=$h
    ROWS=(); ROWLEN=(); SHOWN=()
    for line in "${HIST[@]}"; do ui_panel_wrap "$line"; done
    DIRTY=1
}

# The process itself: reads what the commands print (stdin), until every writer has closed the pipe.
# If the main script is killed hard, its children may still be printing: they must not get a broken pipe (that could stop
# an installer half way), so the process keeps reading and passes the text on to the terminal like "tee" does.
ui_panel_proc() {
    local chunk rc now last_draw=0 LGEN=0 PCOL=1 PROW=2 PW=40 PH=20 PARTIAL="" DIRTY=1 GONE=0
    local -a HIST=() ROWS=() ROWLEN=() SHOWN=()
    trap '' INT                                         # Ctrl+C is handled by the main script
    exec 5>> "$OUTPUT_LOG"                              # the log gets everything, exactly as printed
    ui_panel_relayout
    while :; do
        chunk=""
        IFS= read -r -N 4096 -t "$PANEL_POLL" chunk; rc=$?
        (( GONE )) || kill -0 "$$" 2> /dev/null || GONE=1     # $$ is the main script, also in this subshell
        if [[ -n $chunk ]]; then
            printf '%s' "$chunk" >&5
            if (( GONE )); then printf '%s' "$chunk" >&4; else ui_panel_feed "$chunk"; fi
        fi
        if (( ! GONE )); then
            ui_panel_relayout
            if (( DIRTY )); then
                now=${EPOCHREALTIME//[!0-9]/}
                if (( rc != 0 || now - last_draw >= 40000 )); then ui_panel_draw; last_draw=$now; fi   # at most ~25 redraws a second
            fi
        fi
        (( rc == 1 )) && break                          # end of input
    done
    (( GONE )) || ui_panel_draw
}

# Put the terminal back the way it was
ui_restore_terminal() {
    printf '\e[0m\e[r\e[?25h\e[%d;1H\n' "$L" >&4
}

# When the script ends the picture is drawn once more (a resize may have wiped it) (side-by-side layout)
ui_final_frame() {
    (( GAME_ON )) && return 0                           # leave the game's last screen standing
    [[ $LAYOUT == side && $ART_NAME != none ]] || return 0
    ui_draw_static_side resize
    ART_LAST=-1
    ui_tick 0
}

# Runs in the background: draws a frame every TICK seconds until the main script is gone
ui_animator() {
    local parent=$1 t=0 size
    trap '' INT                    # Ctrl+C is handled by the main script
    trap 'ui_final_frame; exit 0' TERM
    ui_tick 0
    while kill -0 "$parent" 2> /dev/null; do
        sleep "$TICK"
        t=$(( t + 1 ))
        ui_tick "$t"
        ui_draw_bar
        if (( t % 8 == 0 )); then                      # window resized? lay everything out again
            size=$(stty size <&4 2> /dev/null)
            if [[ -n $size && $size != "$L $C" ]]; then
                L=${size% *}; C=${size#* }
                ui_layout; ui_load_scene
                if [[ $LAYOUT == side ]]; then
                    LAYOUT_GEN=$(( LAYOUT_GEN + 1 )); ui_publish_layout
                    sleep 0.3                              # let the output panel move first
                    ui_draw_static resize
                else
                    ui_draw_static full
                fi
                ui_publish_game
                ui_tick "$t"
            fi
        fi
    done
    (( GAME_ON )) && ui_game_restore
    ui_final_frame
    ui_restore_terminal            # the main script died without cleaning up
}

# Tell the animation which task is running.  ui_set_state <tasks done> <label>
ui_set_state() {
    (( UI_ACTIVE )) || return 0
    printf '%s|%s|%s\n' "$1" "$TOTAL_TASKS" "$2" > "$UI_DIR/state"
}

# Marks the start of the next task for the progress bar:  next_task "Name"
next_task() {
    TASK_NUM=$(( TASK_NUM + 1 ))
    ui_set_state $(( TASK_NUM - 1 )) "$1"
}

# Everything done: bar to 100%
ui_finish() {
    (( UI_ACTIVE && GAME_ON )) && printf '%s\n' $(( SECONDS - UI_START )) > "$UI_DIR/elapsed"
    if (( ${#FAILED_STEPS[@]} > 0 )); then
        ui_set_state "$TOTAL_TASKS" "Finished, ${#FAILED_STEPS[@]} step(s) failed"
    else
        ui_set_state "$TOTAL_TASKS" "Finished"
    fi
}

# ---- the Ember Ring game on the right side of the screen (instead of the picture) ----
# Only in the foreground: changing the keyboard settings from the background would stop the script.
ui_in_foreground() {
    local stat pgrp tpgid
    { read -r stat < "/proc/$$/stat"; } 2> /dev/null || return 1
    read -r _ _ pgrp _ _ tpgid _ <<< "${stat##*) }"
    [[ $pgrp == "$tpgid" ]]
}

# Only when this script is root (or with --demo): without that, a "sudo" inside a step could ask for the password
# on the same keyboard the game is reading.
ui_game_possible() {
    (( NO_GAME == 0 && (EUID == 0 || DEMO) )) || return 1
    [[ $LAYOUT == side && $ART_NAME != none ]] || return 1
    ui_in_foreground || return 1
    (( BASH_VERSINFO[0] >= 5 )) && { : < /dev/tty; } 2> /dev/null      # the game keeps time with EPOCHREALTIME
}

# ---- The Ember Ring: the game, in bash alone ----------------------------------------------------------------
# It runs in its own background shell, draws into the right side of the screen and reads clicks from the
# terminal. All its variables are locals of dd_main, which the functions it calls can see and change.
# Positions are in hundredths of a "unit" (250 to a picture pixel), times in milliseconds. The picture is
# made of half blocks, so every character holds two pixels: the arrays ending in T are the upper ones and
# those ending in B (and U) the lower ones, all indexed by character cell of the cave; SEEN and TXT, which
# say what is on the screen, are indexed by character cell of the field.

# ---- arithmetic ----
dd_hyp() {   # dd_hyp dx dy: the length of that line, in R
    local -i a b n
    (( a = $1 < 0 ? -($1) : $1, b = $2 < 0 ? -($2) : $2, n = a*a + b*b, a += b ))
    if (( a )); then
        while (( b = (a + n / a) / 2, b < a )); do (( a = b )); done
    fi
    R=$a
}

dd_root() {   # dd_root n: the whole square root, in R
    local -i n=$1 a b
    (( a = n > 0 ? n : 0 ))
    if (( a )); then
        while (( b = (a + n / a) / 2, b < a )); do (( a = b )); done
    fi
    R=$a
}

dd_toward() {   # dd_toward x y tx ty squash: direction (UX UY, in thousandths) and distance (DIST)
    local -i dx dy
    (( dx = $3 - $1, dy = ($4 - $2) * 100 / $5 ))
    dd_hyp $dx $dy
    DIST=$R
    if (( R )); then (( UX = dx * 1000 / R, UY = dy * 1000 / R )); else UX=0 UY=0; fi
}

# ---- the Ember Ring: a cave seen from high above, larger than the field, which shows a part of it ----
dd_fill() {   # dd_fill column row wide high kind: a block of tiles
    local -i c r
    for (( r = $2; r < $2 + $4; r++ )); do
        for (( c = $1; c < $1 + $3; c++ )); do
            (( c >= 0 && c < MW && r >= 0 && r < MH )) && TILE[r * MW + c]=$5
        done
    done
}

dd_place() {   # dd_place column row wide high kind: the same, but only where all of it is still plain floor
    local -i c r
    for (( r = $2; r < $2 + $4; r++ )); do
        for (( c = $1; c < $1 + $3; c++ )); do (( TILE[r * MW + c] )) && return; done
    done
    dd_fill "$@"
}

dd_level() {   # the cave, about three views wide and high, in tiles of four pixels: 0 floor, 1 rock, 2 lava,
               # 3 bridge, 4 column, 5 a gate in the wall, 6 tomb, 7 crystal, 8 a pit the orcs climb out of
    local -i c r i k x y e cx cy rc
    (( cx = MW / 2, cy = MH / 2 ))
    TILE=() SOLID=() STOPS=() GATEX=() GATEY=()
    for (( i = 0; i < MW * MH; i++ )); do
        (( c = i % MW, r = i / MW, x = c < MW - 1 - c ? c : MW - 1 - c, y = r < MH - 1 - r ? r : MH - 1 - r,
           TILE[i] = x < 2 || y < 2 || r < 4 || x + y < 6 ))  # the far wall is the thickest
    done
    for (( r = cy - 7; r <= cy + 7; r++ )); do                    # the middle: a ring of lava with four bridges
        for (( c = cx - 9; c <= cx + 9; c++ )); do
            (( x = 2 * c + 1 - MW, y = 2 * r + 1 - MH, e = x * x * 1000000 / 256 + y * y * 1000000 / 144 ))
            (( e > 360000 && e <= 1000000 )) && (( TILE[r * MW + c] = x >= -2 && x <= 2 || y >= -2 && y <= 2 ? 3 : 2 ))
        done
    done
    (( rc = MW * 3 / 4 ))
    for (( r = 9; r < MH - 9; r++ )); do                          # east: a river of lava with three bridges
        (( y = r > cy ? r - cy : cy - r, k = y <= 1 || y >= 8 && y <= 9 ? 3 : 2 ))
        dd_fill $rc $r 3 1 $k
    done
    for x in $(( MW / 6 )) $cx $(( MW * 7 / 8 )); do              # eight pits about the floor
        for y in $(( MH / 6 )) $cy $(( MH * 5 / 6 )); do
            (( x == cx && y == cy )) && continue
            dd_fill $x $y 2 2 8
            GATEX+=($(( (x + 1) * TW ))) GATEY+=($(( (y + 1) * TH )))
        done
    done
    for x in $(( MW / 3 )) $(( MW * 2 / 3 )); do                  # and eight gates in the walls
        dd_fill $(( x - 1 )) 2 2 2 5
        dd_fill $(( x - 1 )) $(( MH - 2 )) 2 2 5
        dd_fill $(( x - 1 )) 4 2 2 0
        dd_fill $(( x - 1 )) $(( MH - 4 )) 2 2 0
        GATEX+=($(( x * TW )) $(( x * TW ))) GATEY+=($(( 5 * TH )) $(( (MH - 3) * TH )))
    done
    for y in $(( MH / 3 )) $(( MH * 2 / 3 )); do
        dd_fill 0 $(( y - 1 )) 2 2 5
        dd_fill $(( MW - 2 )) $(( y - 1 )) 2 2 5
        dd_fill 2 $(( y - 1 )) 2 2 0
        dd_fill $(( MW - 4 )) $(( y - 1 )) 2 2 0
        GATEX+=($(( 3 * TW )) $(( (MW - 3) * TW ))) GATEY+=($(( y * TH )) $(( y * TH )))
    done
    for (( r = 6; r <= cy - 10; r += 7 )); do                     # north: a hall of columns
        for (( c = 9; c < MW - 10; c += 9 )); do dd_place $c $r 2 2 4; done
    done
    for (( r = MH - 8; r >= cy + 9; r -= 6 )); do                 # south: rows of tombs
        for (( c = 7 + r % 2 * 4; c < MW - 12; c += 11 )); do dd_place $c $r 4 2 6; done
    done
    for (( i = 0; i < 10; i++ )); do                              # west: a grove of crystals
        dd_place $(( 5 + i * 7 % (cx - 17) )) $(( cy - 9 + i * 5 % 19 )) 2 $(( 1 + i % 2 )) 7
    done
    for (( i = 0; i < MW * MH; i++ )); do
        (( k = TILE[i], SOLID[i] = k == 1 || k == 2 || k >= 4 && k <= 7,
           STOPS[i] = k == 1 || k == 4 || k == 5 || k == 7 ))     # magic flies over lava and low tombs
    done
}

dd_open_near() {   # dd_open_near x y: that point if one can stand there, else the middle of a free tile close by
    local -i x=$1 y=$2 col row rad c r d mx my best=-1
    (( x < TW && (x = TW), x > WW - TW && (x = WW - TW), y < TH && (y = TH), y > WH - TH && (y = WH - TH),
       col = x / TW, row = y / TH ))
    if (( !SOLID[row * MW + col] )); then SX=$x SY=$y; return; fi
    for (( rad = 1; rad < MW && best < 0; rad++ )); do            # look in wider and wider squares around it
        for (( r = row - rad; r <= row + rad; r++ )); do
            (( r >= 0 && r < MH )) || continue
            for (( c = col - rad; c <= col + rad; c += r == row - rad || r == row + rad ? 1 : 2 * rad )); do
                (( c >= 0 && c < MW && !SOLID[r * MW + c] )) || continue
                (( mx = c * TW + TW / 2, my = r * TH + TH / 2, d = (mx - x) * (mx - x) + (my - y) * (my - y) ))
                (( best < 0 || d < best )) && (( best = d, SX = mx, SY = my ))
            done
        done
    done
}

dd_flow() {   # dd_flow name queue count: take the way kept in name (steps plus one, 0: not reached) up to "count"
              # tiles further, from those waiting in queue; true when it is done. It goes on from HEAD, and stops a
              # little after it has reached every tile marked in WANT, of which there are LEFT
    local -n far=$1 queue=$2
    local -i head=HEAD c n last=HEAD+$3
    local next
    for (( ; head < ${#queue[@]} && head < last; head++ )); do
        (( c = queue[head], n = far[c] + 1 ))
        (( n > LIMIT )) && return 0
        (( WANT[c] )) && (( WANT[c] = 0, --LEFT == 0 && (LIMIT = n + 3) ))
        for next in $(( c - MW )) $(( c - 1 )) $(( c + 1 )) $(( c + MW )); do
            (( SOLID[next] || far[next] )) && continue
            far[next]=$n
            queue+=($next)
        done
    done
    HEAD=head
    (( head >= ${#queue[@]} ))
}

dd_clear() {   # dd_clear x y tx ty: can one walk straight from here to there?
    local -i x=$1 y=$2 dx dy n i
    (( dx = $3 - x, dy = $4 - y, n = (dx < 0 ? -dx : dx) * 3 / TW + (dy < 0 ? -dy : dy) * 3 / TH + 1 ))
    (( n <= 60 )) || return 1                                    # too far to look: go tile by tile
    for (( i = 1; i <= n; i++ )); do
        (( SOLID[(y + dy * i / n) / TH * MW + (x + dx * i / n) / TW] )) && return 1
    done
    return 0
}

dd_aim() {   # dd_aim x y tx ty steps: what to head for, straight there or the next tile on the way, in TX TY
    local -n steps=$5
    local -i here next best pick=-1 dc dr
    if dd_clear $1 $2 $3 $4; then TX=$3 TY=$4; return; fi
    (( here = $2 / TH * MW + $1 / TW, best = steps[here] ))
    for dr in -1 0 1; do
        for dc in -1 0 1; do
            (( next = here + dr * MW + dc, steps[next] && steps[next] < best )) || continue
            (( dr && dc && (SOLID[here + dc] || SOLID[here + dr * MW]) )) && continue      # no cutting corners
            (( best = steps[next], pick = next ))
        done
    done
    if (( pick < 0 )); then TX=$3 TY=$4; return; fi
    (( TX = pick % MW * TW + TW / 2, TY = pick / MW * TH + TH / 2 ))
}

dd_go() {   # dd_go x y nx ny: take that step, or slide along whatever is in the way; where he ends up in SX SY
    local -i x=$1 y=$2 nx=$3 ny=$4
    if (( !SOLID[ny / TH * MW + nx / TW] )); then SX=$nx SY=$ny
    elif (( !SOLID[y / TH * MW + nx / TW] )); then SX=$nx SY=$y
    elif (( !SOLID[ny / TH * MW + x / TW] )); then SX=$x SY=$ny
    else SX=$x SY=$y
    fi
}

dd_goal() {   # dd_goal x y: send him as near to (x, y) as one can stand
    local -a WANT=() steps
    local -i LEFT=1 HEAD=0 LIMIT=200 at                         # its own, not those of the way the orcs take
    dd_open_near $1 $2
    (( GX = SX, GY = SY, WANT[WY / TH * MW + WX / TW] = 1, at = GY / TH * MW + GX / TW ))
    FG=()
    FG[at]=1 steps=($at)
    dd_flow FG steps 100000
}

# ---- the rules ----
dd_new() {   # a fresh game, waiting for the first click
    dd_open_near $(( WW / 2 )) $(( WH / 2 ))
    (( WX = SX, WY = SY, GX = SX, GY = SY, FACE = 0, HEARTS = 3, KILLS = 0, CLOCK = 0, NEXT_ORC = 500,
       NEXT_SHOT = 0, SAFE_UNTIL = 0, FLOWAT = -1, BUSY = 0, CC = -1, MOVED = 1 ))
    MODE=ready
    OX=() OY=() OF=() OB=() BX=() BY=() BVX=() BVY=()
    PX=() PY=() PZ=() PVX=() PVY=() PUP=() PC=() FLX=() FLY=() FLT=() FLK=()
    dd_camera
}

dd_click() {   # dd_click button x y: left shoots at (x, y), right or middle sends him there
    if [[ $MODE == fallen ]]; then
        (( NOW - FELL < 1000 )) && return
        dd_new                                  # the view it was made in is gone, so the click only restarts
        dd_repaint
        MODE=playing
        return
    fi
    MODE=playing
    if (( $1 )); then dd_goal $2 $3; return; fi
    dd_toward $WX $(( WY - 1500 )) $2 $3 100
    (( DIST && CLOCK >= NEXT_SHOT )) || return
    (( BALL_N++, NEXT_SHOT = CLOCK + 200, FACE = UX >= 0 ? 0 : 1 ))
    BX[BALL_N]=$WX BY[BALL_N]=$(( WY - 1500 )) BVX[BALL_N]=$(( UX * 12 )) BVY[BALL_N]=$(( UY * 12 ))
    dd_flash $(( WX + UX * 3 / 4 )) $(( WY - 1500 + UY * 3 / 4 )) shot
}

dd_key() {   # keys for terminals that keep the right click for themselves: WASD and arrows run, P pauses
    local -i dx=0 dy=0
    case $1 in
        p) if [[ $MODE == playing ]]; then MODE=paused; elif [[ $MODE == paused ]]; then MODE=playing; fi
           return ;;
        w) dy=-2500 ;; s) dy=2500 ;; a) dx=-2500 ;; d) dx=2500 ;;
        *) return ;;
    esac
    [[ $MODE == ready || $MODE == playing ]] || return
    dd_goal $(( WX + dx )) $(( WY + dy ))
    MODE=playing
}

dd_walk() {
    local -i reach
    (( WX == GX && WY == GY )) && return
    dd_aim $WX $WY $GX $GY FG
    dd_toward $WX $WY $TX $TY 85
    (( reach = 5000 * DT / 1000 ))
    if (( DIST <= reach )); then
        if (( TX == GX && TY == GY )); then (( WX = GX, WY = GY )); return; fi
        dd_go $WX $WY $TX $TY
    else
        dd_go $WX $WY $(( WX + UX * reach / 1000 )) $(( WY + UY * reach * 85 / 100000 ))
    fi
    (( WX = SX, WY = SY, FACE = UX > 100 ? 0 : UX < -100 ? 1 : FACE ))
}

dd_spawn() {   # a new orc from a pit or gate just out of sight; they come faster the longer he lives
    local -i wait i dx dy gx gy vw vh d best=-1 pick=0
    local -a free=()
    (( CLOCK < NEXT_ORC )) && return
    (( wait = 1500 - CLOCK / 40, wait < 400 && (wait = 400), NEXT_ORC = CLOCK + wait * (70 + RANDOM % 61) / 100 ))
    (( ${#OX[@]} >= 12 )) && return
    (( vw = DW * 10000 / K, vh = DH * 10000 / K ))                 # the size of the view
    for i in "${!GATEX[@]}"; do             # never one in view or close by: it must be seen coming before it bites
        (( gx = GATEX[i] * K / 10000 - CC, gy = GATEY[i] * K / 20000 - CR ))
        (( gx > -7 && gx < DW + 7 && gy > -1 && gy < DR + 7 )) && continue
        (( dx = GATEX[i] - WX, dx < 0 && (dx = -dx), dy = GATEY[i] - WY, dy < 0 && (dy = -dy), d = dx + dy ))
        (( d > 6000 && dx <= FARX && dy <= FARY )) || continue      # from further it would only give up
        (( dx < vw * 13 / 10 && dy < vh * 13 / 10 )) && free+=($i)
        (( best < 0 || d < best )) && (( best = d, pick = i ))     # none close by: the nearest of the rest
    done
    (( best >= 0 )) || return
    (( ${#free[@]} )) && pick=${free[RANDOM % ${#free[@]}]}
    (( ORC_N++ ))
    OX[ORC_N]=${GATEX[pick]} OY[ORC_N]=${GATEY[pick]} OF[ORC_N]=0 OB[ORC_N]=$(( CLOCK + RANDOM % 900 ))
}

dd_chase() {   # the way to Orrin from where the orcs are, worked out a part at a time so that no frame waits long
    local -i i at cell need=0
    if (( !BUSY )); then
        local -n known=$READY
        (( cell = WY / TH * MW + WX / TW, need = cell != FLOWAT ))
        for i in "${!OX[@]}"; do (( at = OY[i] / TH * MW + OX[i] / TW, known[at] || (need = 1) )); done
        (( need )) || return
        WANT=()
        (( FLOWAT = cell, BUSY = 1, HEAD = 0, LIMIT = 200, LEFT = 0 ))
        for i in "${!OX[@]}"; do
            (( at = OY[i] / TH * MW + OX[i] / TW ))
            (( WANT[at] )) || (( WANT[at] = 1, LEFT++ ))
        done
        local -n spare=$SPARE
        spare=()
        spare[cell]=1 TODO=($cell)
    fi
    dd_flow $SPARE TODO 350 || return
    local ready=$READY
    READY=$SPARE SPARE=$ready BUSY=0                             # the new way is ready: the old one is worked on next
}

dd_march() {
    local -i i speed step weave p
    for i in "${!OX[@]}"; do                                     # one left far behind gives up
        (( (OX[i] - WX) * (OX[i] - WX) > FARX * FARX || (OY[i] - WY) * (OY[i] - WY) > FARY * FARY )) &&
            unset "OX[$i]" "OY[$i]" "OF[$i]" "OB[$i]"
    done
    (( ${#OX[@]} )) || return
    dd_chase
    (( speed = 1800 + CLOCK / 70, speed > 3400 && (speed = 3400), step = speed * DT / 1000 ))
    for i in "${!OX[@]}"; do
        dd_aim ${OX[i]} ${OY[i]} $WX $WY $READY
        dd_toward ${OX[i]} ${OY[i]} $TX $TY 85
        weave=0                                                  # not all in one line on the straight run at him
        if (( TX == WX && TY == WY )); then
            (( p = (CLOCK * 3 + OB[i] * 7) % 6283,
               weave = p < 1571 ? p * 350 / 1571 : p < 4712 ? 350 - (p - 1571) * 350 / 1571
                                                            : (p - 4712) * 350 / 1571 - 350 ))
        fi
        dd_go ${OX[i]} ${OY[i]} $(( OX[i] + (UX - UY * weave / 1000) * step / 1000 )) \
                                $(( OY[i] + (UY + UX * weave / 1000) * step * 85 / 100000 ))
        (( OX[i] = SX, OY[i] = SY, OF[i] = UX > 150 ? 0 : UX < -150 ? 1 : OF[i] ))
    done
}

dd_fight() {   # balls that hit orcs or stone, and orcs that reach him
    local -i i o looks back x y dx dy hit stone
    for i in "${!BX[@]}"; do
        (( BX[i] += BVX[i] * DT / 1000, BY[i] += BVY[i] * DT / 1000, looks = (120 * DT + 3999) / 4000 ))
        hit=-1 stone=0
        for (( back = looks; back >= 0; back-- )); do           # look all along the way it came
            (( x = BX[i] - BVX[i] * DT * back / (1000 * looks), y = BY[i] - BVY[i] * DT * back / (1000 * looks) ))
            for o in "${!OX[@]}"; do
                if (( OX[o] - x <= 1200 && x - OX[o] <= 1200 && OY[o] - 1300 - y <= 1400 && y - OY[o] + 1300 <= 1400 )); then
                    hit=$o
                    break
                fi
            done
            (( hit >= 0 )) && break
            (( x >= 0 && STOPS[(y + 1500) / TH * MW + x / TW] )) && { stone=1; break; }     # the floor under it
        done
        (( dx = x * K / 10000 - CC, dy = y * K / 20000 - CR ))
        if (( hit >= 0 )); then
            dd_show_kill ${OX[hit]} ${OY[hit]} $(( BVX[i] / 12 )) $(( BVY[i] / 12 ))
            unset "OX[$hit]" "OY[$hit]" "OF[$hit]" "OB[$hit]"
            (( KILLS++, KILLS > BEST && (BEST = KILLS) ))
        elif (( stone )); then dd_flash $x $y spark
        elif (( dx < -4 || dx > DW + 4 || dy < -4 || dy > DR + 4 )); then :      # it has flown out of sight
        else continue
        fi
        unset "BX[$i]" "BY[$i]" "BVX[$i]" "BVY[$i]"
    done
    for o in "${!OX[@]}"; do
        (( dx = OX[o] - WX, dy = (OY[o] - WY) * 12 / 10, dx*dx + dy*dy < 1960000 && CLOCK >= SAFE_UNTIL )) || continue
        unset "OX[$o]" "OY[$o]" "OF[$o]" "OB[$o]"
        (( HEARTS--, SAFE_UNTIL = CLOCK + 1500 ))
        dd_show_hurt
        break
    done
}

dd_step() {   # one tick of the game
    [[ $MODE == playing ]] || return
    (( CLOCK += DT ))
    dd_walk
    dd_spawn
    dd_march
    dd_fight
    (( HEARTS > 0 )) || { MODE=fallen; FELL=$NOW; }
}

# ---- flying pieces and flashes ----
dd_code() {   # dd_code r g b: that colour the way this terminal wants it, in R
    local -i r=$1 g=$2 b=$3 hi lo n
    (( r > 255 && (r = 255), g > 255 && (g = 255), b > 255 && (b = 255) ))
    if (( TRUECOLOR )); then R="2;$r;$g;$b"; return; fi
    (( hi = r > g ? (r > b ? r : b) : (g > b ? g : b), lo = r < g ? (r < b ? r : b) : (g < b ? g : b) ))
    if (( hi - lo < 24 )); then                                  # the grey ramp is finer than the colour cube
        (( n = ((r + g + b) / 3 - 3) / 10, n < 0 && (n = 0), n > 23 && (n = 23), n += 232 ))
    else
        (( n = 16 + 36 * (r < 48 ? 0 : r < 115 ? 1 : (r - 35) / 40) + 6 * (g < 48 ? 0 : g < 115 ? 1 : (g - 35) / 40)
               + (b < 48 ? 0 : b < 115 ? 1 : (b - 35) / 40) ))
    fi
    R="5;$n"
}

dd_inks() {   # the colours of the pieces that fly off
    local -a rgb=("170 24 14" "230 50 30" "128 222 64" "240 232 200")
    local -i i
    local c
    for i in "${!rgb[@]}"; do
        c=(${rgb[i]})
        dd_code ${c[0]} ${c[1]} ${c[2]}; PIECE[i]=$R
    done
}

dd_flash() {   # dd_flash x y kind: a short burst of light
    (( FLASH_N++ ))
    FLX[FLASH_N]=$1 FLY[FLASH_N]=$2 FLT[FLASH_N]=0 FLK[FLASH_N]=$3
}

dd_throw() {   # dd_throw x y dx dy count: pieces that fly and are gone when they come down
    local -a colours=(0 1 2 2 3)
    local -i i
    for (( i = 0; i < $5 && ${#PX[@]} < 24; i++ )); do
        (( BIT_N++ ))
        PX[BIT_N]=$1 PY[BIT_N]=$2 PZ[BIT_N]=$(( 300 + RANDOM % 600 )) PC[BIT_N]=${colours[RANDOM % 5]}
        PVX[BIT_N]=$(( RANDOM % 5200 - 2600 + $3 * 26 / 10 ))
        PVY[BIT_N]=$(( (RANDOM % 5200 - 2600 + $4 * 26 / 10) * 75 / 100 ))
        PUP[BIT_N]=$(( 800 + RANDOM % 2600 ))
    done
}

dd_effects() {   # move the flying pieces and let the flashes fade
    local -i i
    for i in "${!PX[@]}"; do
        (( PX[i] += PVX[i] * DT / 1000, PY[i] += PVY[i] * DT / 1000, PZ[i] += PUP[i] * DT / 1000,
           PUP[i] -= 95 * DT / 10 ))
        (( PZ[i] > 0 )) && continue
        unset "PX[$i]" "PY[$i]" "PZ[$i]" "PVX[$i]" "PVY[$i]" "PUP[$i]" "PC[$i]"
    done
    for i in "${!FLT[@]}"; do
        (( FLT[i] += DT, FLT[i] < 220 )) && continue
        unset "FLX[$i]" "FLY[$i]" "FLT[$i]" "FLK[$i]"
    done
}

dd_show_kill() {   # dd_show_kill x y dx dy: an orc bursts
    dd_throw $1 $2 $3 $4 5
    dd_flash $1 $(( $2 - 1300 )) kill
}

dd_show_hurt() {
    dd_throw $WX $WY 0 0 5
    dd_flash $WX $(( WY - 1500 )) hurt
}

# ---- the floor: painted once for a size ----
dd_paint() {   # the whole cave, tile by tile, in plain calm colours so that the small figures stand out.
               # BT BB hold the upper and lower colour of every character of the cave, BG the character ready to send
    local -i c r i j k w above below left right
    local p0 p1 p2 p3 f pair top bottom
    local -A INKT CELL
    local -a spec=(                                             # letter r g b
        "m 43 39 47" "M 50 46 54" "n 34 41 58" "N 40 48 66" "s 50 39 34" "S 58 46 39" "w 32 46 41" "W 38 54 48"
        "e 52 35 39" "E 61 41 45" "D 23 20 27"                  # floors of the five parts, and the shade under a wall
        "T 126 108 98" "F 82 66 60"                             # rock: its top and its face
        "L 236 104 18" "l 112 36 10" "y 255 190 60"             # lava
        "b 134 114 94" "R 190 170 150"                          # bridges
        "H 204 200 216" "I 168 164 182" "C 128 124 144" "Q 80 76 94"       # columns
        "G 34 6 6" "V 196 40 24"                                # gates in the wall
        "t 150 146 160" "u 104 100 112" "v 62 58 70"            # tombs
        "x 176 246 255" "z 70 178 214" "Z 34 92 134"            # crystals
        "k 12 3 4" "p 140 36 22" )                              # pits
    for pair in "${spec[@]}"; do
        local -a one=($pair)
        dd_code ${one[1]} ${one[2]} ${one[3]}; INKT[${one[0]}]=$R
    done
    BT=() BB=() BG=()
    for (( i = 0; i < MW * MH; i++ )); do
        (( c = i % MW, r = i / MW, k = TILE[i], above = r ? TILE[i - MW] : 1, below = r < MH - 1 ? TILE[i + MW] : 1,
           left = c ? TILE[i - 1] : 1, right = c < MW - 1 ? TILE[i + 1] : 1 ))
        if (( r < MH / 3 )); then f=n                            # the colour of the floor says where one is
        elif (( r >= MH * 2 / 3 )); then f=s
        elif (( c < MW / 3 )); then f=w
        elif (( c >= MW * 2 / 3 )); then f=e
        else f=m
        fi
        (( (c / 2 + r / 2) & 1 )) && f=${f^}
        p1=$f$f$f$f p2=$f$f$f$f p3=$f$f$f$f p0=$p1
        case $k in
            0) (( above == 1 || above == 4 || above == 6 || above == 7 )) && p0=DDDD ;;
            1) p0=TTTT p1=TTTT p2=TTTT p3=TTTT
               (( below != 1 && below != 5 )) && p2=FFFF p3=FFFF ;;
            2) p0=LLLL p1=LLLL p2=LLLL p3=LLLL
               case $(( (c * 7 + r * 13 + c * r) % 6 )) in
                   0) p1=LyLL ;;
                   1) p2=LLyL ;;
                   2) p3=yLLL ;;
               esac
               (( above != 2 )) && p0=llll ;;
            3) p0=bbbb p1=bbbb p2=bbbb p3=bbbb
               (( left == 2 )) && p0=R${p0:1} p1=R${p1:1} p2=R${p2:1} p3=R${p3:1}
               (( right == 2 )) && p0=${p0:0:3}R p1=${p1:0:3}R p2=${p2:0:3}R p3=${p3:0:3}R
               (( above == 2 )) && p0=RRRR
               (( below == 2 )) && p3=RRRR ;;
            4) p0=CCCC p1=CCCC p2=CCCC p3=CCCC
               (( left != 4 )) && p0=ICCC p1=ICCC p2=ICCC p3=ICCC
               (( above != 4 )) && p0=HHHH
               (( below != 4 )) && p3=QQQQ ;;
            5) p0=GGGG p1=GGGG p2=GGGG p3=GGGG
               (( left != 5 )) && p0=VGGG p1=VGGG p2=VGGG p3=VGGG
               (( right != 5 )) && p0=${p0:0:3}V p1=${p1:0:3}V p2=${p2:0:3}V p3=${p3:0:3}V ;;
            6) p0=uuuu p1=uuuu p2=uuuu p3=uuuu
               (( above != 6 )) && p0=tttt p1=uvvu
               (( below != 6 )) && p2=uvvu p3=vvvv ;;
            7) p0=${f}x${f}$f p1=xzZ$f p2=xzZx p3=ZzZz ;;
            8) p0=kkkk p1=kkkk p2=kkkk p3=kkkk
               (( left != 8 )) && p0=pkkk p1=pkkk p2=pkkk p3=pkkk
               (( right != 8 )) && p0=${p0:0:3}p p1=${p1:0:3}p p2=${p2:0:3}p p3=${p3:0:3}p
               (( above != 8 )) && p0=pppp
               (( below != 8 )) && p3=pppp ;;
        esac
        for (( j = 0; j < 4; j++ )); do
            (( w = (2 * r + PAD) * PW + 4 * c + j ))
            top=${p0:j:1} bottom=${p1:j:1}
            pair=$top$bottom
            [[ ${CELL[$pair]} ]] || CELL[$pair]="$E[38;${INKT[$top]};48;${INKT[$bottom]}m▀"
            BT[w]=${INKT[$top]} BB[w]=${INKT[$bottom]} BG[w]=${CELL[$pair]}
            (( w += PW ))
            top=${p2:j:1} bottom=${p3:j:1}
            pair=$top$bottom
            [[ ${CELL[$pair]} ]] || CELL[$pair]="$E[38;${INKT[$top]};48;${INKT[$bottom]}m▀"
            BT[w]=${INKT[$top]} BB[w]=${INKT[$bottom]} BG[w]=${CELL[$pair]}
        done
    done
}

# ---- the figures: each picture is turned into a function that places its pixels ----
dd_compile() {   # dd_compile picture suffix colours: makes dd_s_<picture><suffix>_<flip><parity>
    local -a w=(${DD_ART[$1]})
    local -i ax ay r i dx dy e n=${#w[@]}
    local -n ink=$3
    local line ch set o00="" o01="" o10="" o11=""
    (( ax = w[0], ay = w[1] ))
    for (( r = 2; r < n; r++ )); do
        line=${w[r]}
        for (( i = 0; i < ${#line}; i++ )); do
            ch=${line:i:1}
            [[ $ch == . ]] && continue
            (( dx = i - ax, dy = r - 2 - ay, e = dy + 1 ))
            set="='${ink[$ch]}' "
            if (( dy & 1 )); then o00+="U[b+$(( (dy >> 1) * PW + dx ))]$set" o10+="U[b+$(( (dy >> 1) * PW - dx ))]$set"
            else o00+="T[b+$(( (dy >> 1) * PW + dx ))]$set" o10+="T[b+$(( (dy >> 1) * PW - dx ))]$set"; fi
            if (( e & 1 )); then o01+="U[b+$(( (e >> 1) * PW + dx ))]$set" o11+="U[b+$(( (e >> 1) * PW - dx ))]$set"
            else o01+="T[b+$(( (e >> 1) * PW + dx ))]$set" o11+="T[b+$(( (e >> 1) * PW - dx ))]$set"; fi
        done
    done
    eval "dd_s_$1$2_00() { :; ${o00:-:}; }; dd_s_$1$2_01() { :; ${o01:-:}; }
          dd_s_$1$2_10() { :; ${o10:-:}; }; dd_s_$1$2_11() { :; ${o11:-:}; }"
}

dd_load() {   # the colours and the drawing functions for the figures in a cave this wide
    local pair ch rgb p
    local -i r g b
    dd_pictures
    INK=() HURT=()
    for pair in "${DD_PALETTE[@]}"; do
        ch=${pair%%:*} rgb=${pair#*:}
        r=${rgb%%,*} b=${rgb##*,}
        rgb=${rgb#*,}
        g=${rgb%,*}
        dd_code $r $g $b; INK[$ch]=$R
        dd_code $(( (r + 510) / 3 )) $(( g / 3 )) $(( b / 3 )); HURT[$ch]=$R
    done
    for p in wizard0 wizard1 wizard2; do
        dd_compile $p "" INK
        dd_compile $p h HURT
    done
    for p in orc1 orc2; do dd_compile $p "" INK; done
}

# ---- one frame ----
dd_camera() {   # keep Orrin near the middle of the view (CC CR: the column and row of the cave at its corner);
                # it moves on in one go when he has gone a good way, so that the whole view is not sent all the time
    local -i sx sy cc=CC cr=CR
    (( sx = WX * K / 10000, sy = (WY * K / 10000 - 7) / 2 ))
    (( CC < 0 )) && (( cc = sx - DW / 2, cr = sy - DR / 2 ))            # a new game or view: he is in the middle
    # past three tenths of the view from a side it moves, leaving more of the view ahead of him than behind
    if (( sx - cc < DW * 3 / 10 )); then (( cc = sx - DW * 65 / 100 ))
    elif (( sx - cc > DW * 7 / 10 )); then (( cc = sx - DW * 35 / 100 ))
    fi
    if (( sy - cr < DR * 3 / 10 )); then (( cr = sy - DR * 65 / 100 ))
    elif (( sy - cr > DR * 7 / 10 )); then (( cr = sy - DR * 35 / 100 ))
    fi
    (( cc > PW - DW && (cc = PW - DW), cc < 0 && (cc = 0), cr > PH / 2 - DR && (cr = PH / 2 - DR), cr < 0 && (cr = 0) ))
    (( cc != CC || cr != CR )) && (( CC = cc, CR = cr, MOVED = 1 ))
}

dd_order() {   # dd_order y what: keep the list of things to draw sorted, the far ones first
    local -i i=${#SORT_Y[@]}
    while (( i > 0 && SORT_Y[i - 1] > $1 )); do
        SORT_Y[i]=${SORT_Y[i - 1]} SORT_W[i]=${SORT_W[i - 1]}
        (( i-- ))
    done
    SORT_Y[i]=$1 SORT_W[i]=$2
}

dd_glow() {   # the blue light about the crystal of his staff: it breathes, and flares when he has just shot
    local -i px py r dx dy d beat
    (( px = WX * K / 10000 + (FACE ? -5 : 5), py = WY * K / 10000 - 13,
       beat = NOW / 200 % 6, beat > 3 && (beat = 6 - beat), r = 3 + beat / 2 ))
    [[ $MODE == playing ]] && (( CLOCK < NEXT_SHOT )) && r=6
    for (( dy = -r; dy <= r; dy++ )); do
        for (( dx = -r; dx <= r; dx++ )); do                     # round, and fainter the further out
            (( d = dx * dx + dy * dy, d <= r * r )) || continue
            dd_dot $(( px + dx )) $(( py + dy )) "${GLOW[(d > 2) + (d > 8)]}"
        done
    done
}

dd_put() {   # dd_put picture flip x y: a figure with its feet at (x, y), if it is in view
    local -i px py b
    (( px = $3 * K / 10000, py = $4 * K / 10000 ))
    (( px - CC > -8 && px - CC < DW + 8 && py / 2 - CR > -2 && py / 2 - CR < DR + 9 )) || return
    (( b = (py / 2 + PAD) * PW + px ))
    "dd_s_$1_$2$(( py & 1 ))"
}

dd_dot() {   # dd_dot column row colour: one pixel of this frame, counted from the corner of the cave
    (( $1 >= 0 && $1 < PW && $2 >= 0 && $2 < PH )) || return
    if (( $2 & 1 )); then U[($2 / 2 + PAD) * PW + $1]=$3; else T[($2 / 2 + PAD) * PW + $1]=$3; fi
}

dd_shade() {   # dd_shade x y: the shadow under a figure's feet
    local -i px py i n
    (( px = $1 * K / 10000, py = $2 * K / 10000 + 1 ))
    (( px - CC > -8 && px - CC < DW + 8 && py / 2 - CR > -2 && py / 2 - CR < DR + 9 )) || return
    for (( i = px - 3; i <= px + 4; i++ )); do
        (( n = (py / 2 + PAD) * PW + i ))
        if (( py & 1 )); then U[n]=$SHADOW; else T[n]=$SHADOW; fi
    done
}

dd_marks() {   # a red mark at the edge of the view for every orc that is still out of sight
    local -i i px py
    for i in "${!OX[@]}"; do
        (( px = OX[i] * K / 10000 - CC, py = OY[i] * K / 10000 - 5 - CR * 2 ))
        (( px >= 0 && px < DW && py >= 0 && py < DH )) && continue
        (( px < 0 && (px = 0), px > DW - 2 && (px = DW - 2), py < 0 && (py = 0), py > DH - 2 && (py = DH - 2),
           px += CC, py += CR * 2 ))
        dd_dot $px $py "${BURST[hurt]}"
        dd_dot $(( px + 1 )) $py "${BURST[hurt]}"
        dd_dot $px $(( py + 1 )) "${BURST[hurt]}"
        dd_dot $(( px + 1 )) $(( py + 1 )) "${BURST[hurt]}"
    done
}

dd_figures() {   # everybody, the far ones first
    local -i i pose
    local what suffix=""
    local -a SORT_Y=() SORT_W=()
    for i in "${!OX[@]}"; do dd_order ${OY[i]} "o $i"; done
    dd_order $WY w
    for what in "${SORT_W[@]}"; do
        case $what in
            w) pose=0
               [[ $MODE == playing ]] && (( WX != GX || WY != GY )) && (( pose = 1 + CLOCK / 125 % 2 ))
               [[ $MODE == playing ]] && (( CLOCK < SAFE_UNTIL && CLOCK / 100 % 2 == 0 )) && suffix=h
               dd_put wizard$pose$suffix $FACE $WX $WY ;;
            "o "*) i=${what#o }
               dd_put orc$(( 1 + (CLOCK + OB[i]) / 167 % 2 )) ${OF[i]} ${OX[i]} ${OY[i]} ;;
        esac
    done
}

dd_magic() {   # balls, flying pieces and flashes
    local -i i px py k rad dx dy
    for i in "${!BX[@]}"; do
        for (( k = 2; k >= 0; k-- )); do                         # a short bright streak
            (( px = (BX[i] - BVX[i] * k / 45) * K / 10000, py = (BY[i] - BVY[i] * k / 45) * K / 10000 ))
            dd_dot $px $py "${MAGIC[k]}"
        done
        dd_dot $px $(( py - 1 )) "${MAGIC[1]}"
        dd_dot $px $(( py + 1 )) "${MAGIC[1]}"
        dd_dot $(( px - 1 )) $py "${MAGIC[1]}"
        dd_dot $(( px + 1 )) $py "${MAGIC[1]}"
    done
    for i in "${!PX[@]}"; do
        dd_dot $(( PX[i] * K / 10000 )) $(( (PY[i] - PZ[i]) * K / 10000 )) "${PIECE[PC[i]]}"
    done
    for i in "${!FLT[@]}"; do
        (( px = FLX[i] * K / 10000, py = FLY[i] * K / 10000 ))
        case ${FLK[i]} in
            kill | hurt) (( rad = 1 + FLT[i] / 80 )) ;;
            *) rad=1 ;;
        esac
        for (( dy = -rad; dy <= rad; dy++ )); do                 # a ring that opens
            for (( dx = -rad; dx <= rad; dx++ )); do
                (( k = dx*dx + dy*dy, k <= rad*rad + 1 && k >= (rad - 1) * (rad - 1) && ((dx + dy) & 1) == 0 )) || continue
                dd_dot $(( px + dx )) $(( py + dy )) "${BURST[${FLK[i]}]}"
            done
        done
    done
}

dd_text() {   # dd_text row colour text: centred in the view on a dark patch
    local -i col i idx len=${#3}
    (( col = (DW - len) / 2 ))
    for (( i = 0; i < len; i++ )); do
        (( col + i >= 0 && col + i < DW )) || continue
        (( idx = $1 * DW + col + i ))
        TXT[idx]="$E[38;$2;48;$PATCH""m${3:i:1}"
        CHANGED[idx]=1
    done
}

dd_words() {   # the words over the view, rebuilt only when what they say changes
    local key="$MODE $NOTE" i
    local -a lines=()
    local -i first n
    [[ $MODE == playing ]] || key+=" $WY $CR $KILLS"
    [[ $key == "$SAID" ]] && return
    SAID=$key
    for i in "${!TXT[@]}"; do CHANGED[i]=1; done
    TXT=()
    case $MODE in
        ready)  lines=("$CYAN" "    THE EMBER RING     " "$YELLOW" "  LEFT CLICK to start  " "$WHITE" "   keep Orrin alive!   ") ;;
        paused) lines=("$YELLOW" "        PAUSED         " "$WHITE" "  click or P to go on  ") ;;
        fallen) printf -v i '   orcs slain: %-6d  ' $KILLS
                lines=("$RED" "   ORRIN HAS FALLEN    " "$WHITE" "$i" "$YELLOW" "  click to try again   ") ;;
    esac
    n=$(( ${#lines[@]} / 2 ))
    if (( n )); then
        (( first = WY * K / 20000 - CR + 2, first > DR - n - 1 && (first = DR - n - 1), first < 0 && (first = 0) ))
        for (( i = 0; i < n; i++ )); do dd_text $(( first + i )) "${lines[i * 2]}" "${lines[i * 2 + 1]}"; done
    fi
    [[ -n $NOTE ]] && dd_text $(( DR - 2 )) "$GREEN" " $NOTE "
}

dd_send() {   # one self-contained piece of a frame: under 1024 bytes, which bash writes to a terminal in one go
    printf '%s' "${E}7${E}[?7l$1${E}[0m${E}[?7h${E}8"
}

dd_hud() {   # the border lines, with hearts and score
    local key="$HEARTS $KILLS $BEST" line i item colour
    local -i used width len inner=$(( BW - 2 ))
    local -a items
    [[ $key == "$HUD" ]] && return
    HUD=$key
    line="$E[1;${BL}H$E[38;$RULE""m┌" used=0
    item=""
    for (( i = 0; i < 3; i++ )); do if (( i < HEARTS )); then item+="♥"; else item+="·"; fi; done
    printf -v i 'orcs %d  best %d' $KILLS $BEST
    items=("$RED" "$item" 3 "$YELLOW" "$i" ${#i} "$WHITE" "Orrin Lampwright" 16)
    for (( width = 0; width < 9; width += 3 )); do
        (( len = items[width + 2] + 2 ))
        (( used + len + 1 <= inner )) || continue
        line+="─$E[38;${items[width]}""m ${items[width + 1]} $E[38;$RULE""m"
        (( used += len + 1 ))
    done
    for (( ; used < inner; used++ )); do line+="─"; done
    dd_send "$line┐"
    line="$E[$BH;${BL}H$E[38;$RULE""m└" used=0
    items=("$CYAN" "L-click shoot" 13 "$WHITE" "R-click run" 11 "$RULE" "P pause" 7)
    for (( width = 0; width < 9; width += 3 )); do
        (( len = items[width + 2] + 2 ))
        (( used + len + 1 <= inner )) || continue
        line+="─$E[38;${items[width]}""m ${items[width + 1]} $E[38;$RULE""m"
        (( used += len + 1 ))
    done
    for (( ; used < inner; used++ )); do line+="─"; done
    dd_send "$line┘"
}

dd_clear_box() {   # dd_clear_box text: the sides of the box, blank inside, with a line of text in the middle
    local blank out="" text=$1
    local -i row
    (( BW > 2 )) || return
    printf -v blank '%*s' $(( BW - 2 )) ''
    for (( row = 2; row < BH; row++ )); do
        out+="$E[$row;${BL}H$E[0m$E[38;$RULE""m│$blank│"
        (( ${#out} + BW > 900 )) && { dd_send "$out"; out=""; }
    done
    if [[ -n $text ]]; then
        text=${text:0:BW}
        out+="$E[$(( BH / 2 ));$(( BL + (BW - ${#text}) / 2 ))H$text"
    fi
    dd_send "$out"
}

dd_repaint() {   # forget what is on screen: everything is drawn again
    SEEN=() HUD="" SAID="" MOVED=1
}

dd_render() {   # compose this frame and send the characters that differ from what is on screen
    local -a now=() cells=()
    local -i c w row col next=-1
    local v out="" ink=""
    T=() U=()
    dd_glow                                 # first: shadows and figures go over the light
    for c in "${!OX[@]}"; do dd_shade ${OX[c]} ${OY[c]}; done
    dd_shade $WX $WY
    dd_figures
    dd_magic
    dd_marks
    for w in "${!T[@]}" "${!U[@]}"; do now[w]=1; done
    if (( MOVED )); then cells=("${ALL[@]}")                      # the view has moved: all of it
    else                                                          # only what a figure is or was on
        for w in "${!now[@]}" "${PREV[@]}"; do
            (( row = w / PW - PAD - CR, col = w % PW - CC, row >= 0 && row < DR && col >= 0 && col < DW )) &&
                cells[row * DW + col]=1
        done
        for c in "${!CHANGED[@]}"; do cells[c]=1; done
    fi
    MOVED=0
    PREV=("${!now[@]}")
    CHANGED=()
    for c in "${!cells[@]}"; do
        (( w = (c / DW + CR + PAD) * PW + c % DW + CC ))
        if [[ ${TXT[c]} ]]; then v=${TXT[c]}
        elif [[ ${T[w]}${U[w]} ]]; then v="$E[38;${T[w]:-${BT[w]}};48;${U[w]:-${BB[w]}}m▀"
        else v=${BG[w]}
        fi
        [[ ${SEEN[c]} == "$v" ]] && continue
        SEEN[c]=$v
        if (( c != next )); then
            out+="$E[$(( FY0 + c / DW ));$(( FX0 + c % DW ))H"
            ink=""
        fi
        (( next = (c + 1) % DW ? c + 1 : -1 ))
        if [[ $v == "$ink" && $v == *▀ ]]; then out+="▀"; else out+=$v; ink=$v; fi
        if (( ${#out} > 900 )); then
            dd_send "$out"
            out="" next=-1
        fi
    done
    [[ -n $out ]] && dd_send "$out"
}

# ---- input, the size of the box and the main loop ----
dd_parse() {   # act on the clicks and keys in IN; a sequence that has not arrived whole waits for the rest
    local mouse=$'^\e\\[<([0-9]+);([0-9]+);([0-9]+)([Mm])' arrow=$'^\e(\\[|O)([ABCD])'
    local part=$'^\e(\\[[0-9;<?]*|O)?$' other=$'^\e(\\[[0-?]*[ -/]*[@-~]|O.)' kind key
    local -i button fx fy
    while [[ -n $IN ]]; do
        if [[ $IN =~ $mouse ]]; then
            (( button = BASH_REMATCH[1], fx = BASH_REMATCH[2] - FX0, fy = BASH_REMATCH[3] - FY0 ))
            kind=${BASH_REMATCH[4]}
            IN=${IN:${#BASH_REMATCH[0]}}
            if [[ $kind == M ]] && (( FITS && (button & 96) == 0 && fx >= 0 && fx < DW && fy >= 0 && fy < DR )); then
                (( PLAYED = 1, TOUCHED = NOW ))
                dd_click $(( button & 3 )) $(( ((fx + CC) * 10000 + 5000) / K )) $(( ((fy + CR) * 2 + 1) * 10000 / K ))
            fi
        elif [[ $IN =~ $arrow ]]; then
            kind=${BASH_REMATCH[2]}
            IN=${IN:${#BASH_REMATCH[0]}}
            (( PLAYED = 1, TOUCHED = NOW ))
            (( FITS )) && case $kind in A) dd_key w ;; B) dd_key s ;; C) dd_key d ;; D) dd_key a ;; esac
        elif [[ $IN =~ $part ]]; then
            break
        elif [[ $IN =~ $other ]]; then
            IN=${IN:${#BASH_REMATCH[0]}}
        else
            key=${IN:0:1}
            IN=${IN:1}
            case $key in
                [qQ]) (( FINISHED )) && QUIT=1 ;;              # leaving is for after the installation
                [wasdpWASDP]) (( PLAYED = 1, TOUCHED = NOW )); (( FITS )) && dd_key "${key,}" ;;
            esac
        fi
    done
}

dd_input() {   # dd_input milliseconds: wait that long, then act on what arrived
    local chunk="" wait
    local -i status
    printf -v wait '%d.%03d' $(( $1 / 1000 )) $(( $1 % 1000 ))
    IFS= read -r -t "$wait" -u "$DD_TTY" chunk
    status=$?
    (( status == 1 )) && read -r -t "$wait" -u "$DD_NEVER"       # no terminal to read from: just wait
    (( NOW = ${EPOCHREALTIME//[!0-9]/} / 1000 ))
    IN+=$chunk
    [[ -n $IN ]] && dd_parse
}

dd_build() {   # dd_build columns rows: the view has this size; the cave behind it is several views wide and high
               # (in a very big window about two). K is the number of pixels for a unit, in hundredths
    local -i i mw mh
    (( DW = $1, DR = $2, DH = DR * 2 ))
    (( FARX = (DW > 64 ? DW : 64) * 375, FARY = (DH > 64 ? DH : 64) * 375 ))    # an orc further off gives up
    (( K = 40, mw = DW * 3 / 4, mh = DH * 3 / 4,
       mw < 60 && (mw = 60), mw > 76 && (mw = 76), mh < 46 && (mh = 46), mh > 56 && (mh = 56) ))
    ALL=()
    for (( i = 0; i < DW * DR; i++ )); do ALL[i]=1; done
    CC=-1 CR=0 PREV=()
    if (( mw == MW && mh == MH )); then dd_camera; return; fi      # the same cave seen through another view
    (( MW = mw, MH = mh, PW = MW * 4, PH = MH * 4, WW = PW * 10000 / K, WH = PH * 10000 / K,
       TW = 40000 / K, TH = 40000 / K ))
    dd_clear_box "digging the cave..."
    dd_level
    dd_load
    dd_paint
    if [[ -z $MODE || $MODE == ready ]]; then
        dd_new
    else                                                        # a game is going on: it goes on in the new cave
        dd_open_near $WX $WY
        (( WX = SX, WY = SY, GX = SX, GY = SY, FLOWAT = -1, BUSY = 0 ))
        OX=() OY=() OF=() OB=() BX=() BY=() BVX=() BVY=() PX=() PY=() PZ=() PVX=() PVY=() PUP=() PC=()
        FLX=() FLY=() FLT=() FLK=()
        dd_camera
    fi
}

dd_box() {   # where the script says to draw; it says so again after every change of the window's size
    local line
    local -a w
    { line=$(< "$DD_DIR/box"); } 2> /dev/null
    w=($line)
    (( ${#w[@]} == 7 )) || return
    if [[ ${w[*]} == "$SAME" ]]; then                             # the whole line: two processes number it
        (( STALE && NOW - STALE_AT > 1500 )) || return
    fi
    # never draw with a box made for a window of another size: wait for the script to catch up
    if [[ $(stty size <&"$DD_TTY" 2> /dev/null) != "${w[1]} ${w[2]}" ]]; then (( STALE )) || STALE=1; return; fi
    if [[ ${w[*]} == "$SAME" ]]; then                             # a resize the script had nothing to say about
        STALE=0
        if (( FITS )); then dd_clear_box ""; dd_repaint; else dd_clear_box "bigger window to play"; fi
        return
    fi
    SAME=${w[*]} BL=${w[3]} BW=${w[4]} BH=${w[5]} STALE=0
    (( FITS = BW - 2 >= 32 && BH - 2 >= 18 ))
    if (( !FITS )); then
        dd_clear_box "bigger window to play"
        return
    fi
    local -i columns=$(( BW - 2 > 128 ? 128 : BW - 2 )) rows=$(( BH - 2 > 60 ? 60 : BH - 2 ))
    (( columns == DW && rows == DR )) || dd_build $columns $rows
    (( FX0 = BL + 1 + (BW - 2 - DW) / 2, FY0 = 2 + (BH - 2 - DR) / 2 ))
    dd_clear_box ""
    dd_repaint
}

dd_main() {   # dd_main state_dir script_pid: play until the installation is over and nobody is playing
    local LC_ALL=C E=$'\e' DD_DIR=$1 parent=$2 DD_TTY DD_NEVER IN="" NOTE="" SAME="" MODE="" HUD="" SAID="" R
    local READY=FWA SPARE=FWB
    local -i NOW LAST WOKE DT=50 FRAME=0 STALE=0 STALE_AT=0 FITS=0 PLAYED=0 TOUCHED=0 QUIT=0 OVER=0
    local -i FINISHED=0 TRUECOLOR=0 K=40 DW=0 DR=0 DH=0 WW=0 WH=0 PAD=8 BL=1 BW=0 BH=0 FX0=1 FY0=1 repair=0
    local -i FARX=0 FARY=0 BUSY=0 HEAD=0 LIMIT=0 LEFT=0 PW=0 PH=0 CC=0 CR=0 MOVED=1 MW=0 MH=0 TW=1 TH=1 FLOWAT=-1 SX SY TX TY UX UY DIST WX=0 WY=0 GX=0 GY=0 FACE=0 HEARTS=3 KILLS=0 BEST=0 CLOCK=0
    local -i NEXT_ORC=0 NEXT_SHOT=0 SAFE_UNTIL=0 FELL=0 ORC_N=0 BALL_N=0 BIT_N=0 FLASH_N=0
    local -a TILE SOLID STOPS FWA FWB FG TODO WANT GATEX GATEY OX OY OF OB BX BY BVX BVY PX PY PZ PVX PVY PUP PC FLX FLY FLT FLK
    local -a BT BB BG ALL T U PREV SEEN CHANGED TXT
    local -a PIECE MAGIC GLOW DD_PALETTE
    local -A DD_ART INK HURT BURST
    local WHITE YELLOW RED GREEN CYAN RULE PATCH SHADOW
    set -f
    trap 'exit 0' TERM HUP                                       # every piece sent restores the terminal itself
    trap 'STALE=1' WINCH
    trap '' INT TTIN
    renice -n 10 -p "$BASHPID" > /dev/null 2>&1                  # the installation beside it comes first
    { exec {DD_TTY}< /dev/tty; } 2> /dev/null || return 1
    exec {DD_NEVER}<> <(:)
    # under sudo COLORTERM is lost, so an xterm-like terminal is taken to show all colours
    [[ $COLORTERM == truecolor || $COLORTERM == 24bit || $TERM == xterm* ]] && TRUECOLOR=1
    dd_code 240 240 240; WHITE=$R
    dd_code 255 214 72; YELLOW=$R
    dd_code 240 64 48; RED=$R
    dd_code 90 240 120; GREEN=$R
    dd_code 104 216 255; CYAN=$R
    dd_code 110 110 122; RULE=$R
    dd_code 16 14 22; PATCH=$R
    dd_code 18 16 22; SHADOW=$R
    dd_code 255 255 255; MAGIC[0]=$R
    dd_code 110 220 255; MAGIC[1]=$R
    dd_code 60 150 236; MAGIC[2]=$R
    dd_code 36 90 180; MAGIC[3]=$R
    dd_code 110 190 255; GLOW[0]=$R
    dd_code 56 110 204; GLOW[1]=$R
    dd_code 42 72 136; GLOW[2]=$R
    dd_code 255 160 50; BURST[kill]=$R
    dd_code 255 60 30; BURST[hurt]=$R
    dd_code 110 200 255; BURST[shot]=$R
    dd_code 170 225 255; BURST[spark]=$R
    dd_inks
    (( NOW = ${EPOCHREALTIME//[!0-9]/} / 1000, LAST = NOW, WOKE = NOW, TOUCHED = NOW ))

    while kill -0 "$parent" 2> /dev/null; do
        (( STALE == 1 )) && (( STALE = 2, STALE_AT = NOW ))
        (( FRAME++ % 4 == 0 || STALE )) && dd_box
        [[ -e $DD_DIR/done ]] && FINISHED=1
        local -i lively=0 wait
        [[ $MODE == playing ]] && lively=1
        [[ $MODE != paused ]] && (( ${#PX[@]} + ${#FLT[@]} )) && lively=1
        (( NOW = ${EPOCHREALTIME//[!0-9]/} / 1000 ))
        # up to 18 frames a second: the time spent on the last one is not waited again
        (( wait = lively ? 55 - (NOW - WOKE) : PLAYED ? 150 : 250, wait < 10 && (wait = 10) ))
        dd_input $wait
        WOKE=$NOW
        (( DT = NOW - LAST, DT > 100 && (DT = 100), DT < 1 && (DT = 1), LAST = NOW ))
        if (( FINISHED && (QUIT || !PLAYED || NOW - TOUCHED > 30000) )); then OVER=1; break; fi
        (( FITS && !STALE )) || continue
        dd_step
        [[ $MODE == paused ]] || dd_effects
        (( FINISHED )) && NOTE="SETUP FINISHED - Q to leave"
        dd_camera
        dd_words
        dd_hud
        if (( FRAME % 3 == 0 )); then                             # repair, row by row, whatever wrote over us
            local -i c
            (( repair = (repair + 1) % DR ))
            for (( c = repair * DW; c < (repair + 1) * DW; c++ )); do SEEN[c]="" CHANGED[c]=1; done
        fi
        dd_render
    done

    (( OVER && !STALE && BW > 2 )) || return 0                    # what stays on screen afterwards
    if (( !FITS )); then dd_clear_box "SETUP FINISHED"; return 0; fi
    OX=() OY=() OF=() OB=() BX=() BY=() BVX=() BVY=() PX=() FLT=()
    MODE=playing SAFE_UNTIL=0 GX=$WX GY=$WY HEARTS=3
    NOTE="SETUP FINISHED"
    if (( BEST == 1 )); then NOTE+=" - 1 orc slain"; elif (( BEST )); then NOTE+=" - $BEST orcs slain"; fi
    dd_camera
    dd_repaint
    dd_words
    dd_hud
    dd_render
    return 0
}

dd_pictures() {   # hand-drawn, a pixel to a letter: "ax ay" (the pixel at the feet) and then the rows, facing right
    DD_PALETTE=(
        # Orrin: cap and brass goggles, face, long beard, coat, cloak, belt, boots, and a long staff forked about a blue crystal
        C:136,138,146 c:96,98,108 g:226,178,72 J:150,236,255 f:242,190,144 d:196,136,102 e:40,26,30
        w:250,250,252 v:200,202,210 r:142,144,152 R:106,108,116 u:132,84,46 s:146,108,70
        l:120,204,255 L:236,252,255 b:112,76,52 m:84,86,96
        # orcs: skin, eyes, horns and tusks, iron cap, leather, cleaver, red cloth, mouth
        G:132,214,66 k:70,138,40 y:255,226,40 t:240,232,200 q:142,146,162 Q:90,94,110 A:174,100,48
        a:116,64,34 x:228,234,246 X:146,156,176 z:192,46,36 D:52,20,20
    )
    local cap="4 14 .........L.. ........lLl. ...CCC..sls. .CCCCCC..s.. .CgJgCgJ.s.. cccccccc.s.."
    local coat="wwfeffef.s.. wwvfddfw.s.. wwwwwwww.s.. mvwwwwwrrf.. mmvwwwvr.s.. mmugvwvu.s.. mmrrrvrR.s.."
    coat+=" mmrrRRrr.s.."
    local orc="4 11 .t.....t... .tqqqqqt... ..qqqqq..x. .QQQQQQQ.xx kGyyGyyGkxX .kGGkkGG.xX ..tDDDt..xX"
    orc+=" .aAAGGAAas. GAAAaaAAGG. G.zzzzz..s."
    DD_ART=(
        [wizard0]="$cap $coat m.bb..bb.s.."
        [wizard1]="$cap $coat mbb....b.s.."
        [wizard2]="$cap $coat .m.bbbb..s.."
        [orc1]="$orc ..kk..kk... .kk....kk.."
        [orc2]="$orc ...kk.kk... ...kk.kk..."
    )
}

# Where the game may draw: the right side, above the progress bar (width 0 = no room just now)
ui_publish_game() {
    (( GAME_ON )) || return 0
    local w=$RP_W
    [[ $ART_NAME == none ]] && w=0
    GAME_GEN=$(( GAME_GEN + 1 ))
    printf '%s %s %s %s %s %s .\n' "$GAME_GEN" "$L" "$C" "$RP_COL" "$w" "$(( L - 1 ))" > "$UI_DIR/box"
}

# Keys arrive one by one without being echoed, and the terminal reports mouse clicks
ui_game_prepare() {
    ui_game_possible || return 0
    GAME_STTY=$(stty -g < /dev/tty 2> /dev/null) || return 0
    stty -echo -icanon min 1 time 0 < /dev/tty || return 0
    printf '\e[?1000h\e[?1006h' >&4
    GAME_ON=1
    trap '' TSTP                                  # Ctrl+Z would leave the mouse reports switched on
    [[ -t 0 ]] && exec 0< /dev/null               # no installer may wait for keys that now belong to the game
}

ui_game_start() {
    (( GAME_ON )) || return 0
    ui_publish_game
    dd_main "$UI_DIR" "$$" >&4 2>> "$OUTPUT_LOG" &
    GAME_PID=$!
}

# Mouse reports off and the keyboard as before; clicks that are still on their way are thrown away
ui_game_restore() {
    local junk
    printf '\e[?1000l\e[?1006l\e[?7h' >&4
    while IFS= read -rs -n 1000 -t 0.1 junk; do :; done < /dev/tty
    stty "$GAME_STTY" < /dev/tty 2> /dev/null
}

ui_game_stop() {
    (( GAME_ON )) || return 0
    GAME_ON=0
    kill "$GAME_PID" 2> /dev/null
    wait "$GAME_PID" 2> /dev/null
    ui_game_restore
}

# The installation is over. Whoever is playing may go on until Q (or half a minute without input);
# if nobody has touched the game it leaves at once.
ui_game_wait() {
    (( UI_ACTIVE && GAME_ON )) || return 0
    : > "$UI_DIR/done"
    trap 'kill "$GAME_PID" 2> /dev/null' INT
    wait "$GAME_PID" 2> /dev/null
}

# Turn the animated screen on (does nothing when it cannot or should not run)
ui_start() {
    [[ -z $NO_ANIMATION ]] || return 0
    [[ -t 1 && -n $TERM && $TERM != dumb ]] || return 0
    exec 4>&1
    local size
    size=$(stty size <&4 2> /dev/null)
    L=${size% *}; C=${size#* }
    if [[ -z $size ]] || (( L < 12 || C < 30 )); then exec 4>&-; return 0; fi
    UI_DIR=$(mktemp -d) || { exec 4>&-; return 0; }
    BAR_DONE=0; BAR_TOTAL=$TOTAL_TASKS; BAR_LABEL="Starting..."
    UI_START=$SECONDS
    touch "$OUTPUT_LOG" 2> /dev/null || OUTPUT_LOG=/dev/null
    printf '\n---- %s  linux_apps_setup_wizard v%s ----\n' "$(date '+%F %T')" "$VERSION" >> "$OUTPUT_LOG"
    APT_ENV=(env DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none)   # no full-screen dialogs
    DPKG_FLAGS=(--force-confdef --force-confold)
    APT_FLAGS=(-o APT::Cmd::Disable-Script-Warning=true -o Dpkg::Progress-Fancy=0
               -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)   # a changed config file: keep the current one
    (( ART_PICKED )) || ui_pick_picture      # the menu may have shown it already
    LAYOUT=plain
    ui_side_fits && LAYOUT=side
    ui_layout
    ui_load_scene
    printf '%s|%s|%s\n' 0 "$TOTAL_TASKS" "Starting..." > "$UI_DIR/state"
    LAYOUT_GEN=1
    [[ $LAYOUT == side ]] && ui_publish_layout
    UI_ACTIVE=1
    ui_draw_static full
    ui_game_prepare
    if [[ $LAYOUT == side ]]; then
        exec > >(ui_panel_proc 2> /dev/null) 2>&1      # a process that draws the output on the left of the screen (and logs it)
    else
        exec > >(tee -ia "$OUTPUT_LOG" >&4) 2>&1       # everything printed goes to the screen AND the log
    fi
    TEE_PID=$!
    ui_animator "$$" > /dev/null 2>&1 &
    ANIM_PID=$!
    ui_game_start
}

# Turn it off again (also runs when the script exits for any reason)
ui_stop() {
    local size i
    (( UI_ACTIVE )) || return 0
    UI_ACTIVE=0
    kill "$ANIM_PID" 2> /dev/null
    wait "$ANIM_PID" 2> /dev/null
    ui_game_stop
    size=$(stty size <&4 2> /dev/null)                 # the window may have been resized
    [[ -n $size ]] && { L=${size% *}; C=${size#* }; }
    ui_draw_bar force                                  # last look at the progress bar
    exec >&4 2>&4                                      # stop using the pipe so the log process can finish
    for (( i = 0; i < 30; i++ )); do
        kill -0 "$TEE_PID" 2> /dev/null || break
        sleep 0.1
    done
    kill "$TEE_PID" 2> /dev/null
    ui_restore_terminal
    rm -rf "$UI_DIR"
    exec 4>&-
}

# ----------------------------------------------------------------------------
# WIZARD ART - the pictures of the animation (generated, do not edit by hand)
# ----------------------------------------------------------------------------
# BEGIN WIZARD ART (written by tools/render_wizard_art.py, do not edit by hand)
wizard_art_data() {    # wizard_art_data <picture number> <size>: gzip + base64
    case $1:$2 in
        0:40) cat <<'EOF'   # laptop, 40 x 40 pixels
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
EOF
            ;;
        0:64) cat <<'EOF'   # laptop, 64 x 64 pixels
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
EOF
            ;;
        0:84) cat <<'EOF'   # laptop, 84 x 84 pixels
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
x1YphcjcBP0fU3LTdUsfAAA=
EOF
            ;;
        0:104) cat <<'EOF'   # laptop, 104 x 104 pixels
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
p97/AUq4/e8RLgAA
EOF
            ;;
        1:40) cat <<'EOF'   # ak, 40 x 40 pixels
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
2rK6A5ZVAPY1LtNjec/qUhH+AyKbxrGuCQAA
EOF
            ;;
        1:64) cat <<'EOF'   # ak, 64 x 64 pixels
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
EOF
            ;;
        1:84) cat <<'EOF'   # ak, 84 x 84 pixels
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
EOF
            ;;
        1:104) cat <<'EOF'   # ak, 104 x 104 pixels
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
IMOlXxEIOm0DB0u73v8AfvQ6aeYtAAA=
EOF
            ;;
        2:40) cat <<'EOF'   # white, 40 x 40 pixels
H4sIAAAAAAAC/0WWy5qCOBCF9zyFexdCBBKW3V5R1G4VBXcoigoiCgr49HMq9Mzkk9ZD/pyqpEpsXW0xtaW1TF1hXdFiRre5uhq0
0WL632UYCmO4r5tyXrOgNR0ctM4bTfOM44KnAT8Ncxq0KlqaEAqYRjOzpRkMGrxqNZfU5GOBpRgatEbrWhpHHENVmKrjMxiT4T7m
Bd455k3koxuKZmLeopha429SXLVZQ/P0zg3MIZ6OfEwuvWk9aabCh9YYKq1TyEvGwv6l5jRvkXeznrxNxNKxRtehaQ4MzhEXeKvx
6vL/tQ7NrD+tNizTGk37kPEEnalCcTRTlZ6N/stNnrmpaDrtmzy1RsvY0EzWTKH7jcZ9FeeBdTIXpjea3umezhptYp9UG418/uJL
DR8V541+0Lr4THWn/ZImD01t5onXDPJqoR3k1qTUpKRTVHkLhyonKSejhfKSYpQVl5GZ3lVoB5qGzNU/jYgatSnTGq2aMguyZzoy
l6zVQgM1UsilgktzKqvK5TZoFnfleviZKCo2hJREV6LwQ5OipwxLJgGWNybIDG3JKR9VsSjrljAIaz5Qi2ICHYGmtSwp0F7UEaom
FYWHscn/dUAnorisaylCoyg0A4EicJkPCQs5mi35fRSKoZPgqhToU4O3qBNRKcx0kQAJQ5nNxoPhAC/8GXwPvr96vS85er3e+PV6
Ws8H241mM2U2HtpDezIZYkj462/0+l879nhZT/aazwAO7Ik9ORz8xYT4hT0c/g+enuzEOW9Ax3Hs89nbrheTyXS6OQ/twV/gfo89
+A7cY0bgYjEJbt7WXS6Xv9Pp1Ats+1uC/d6In7p7iz9PElwtJskt2rrubzM8ezL8M5yxFztZ/LEfzUYjgKsqjUEuCVsuPYcsCezP
Txyb4Q/7qw9wsToYaew1HIEb2xk24O5knRhnp0GvP0KO/lXUBC4bdutNVmTZ7/dPJ2tnMXU3wkCOfgHHyHNdd7Ocrr0omqwmAwJH
j4e1t3CKxAEMKlGpWpV42+35YwhROg6208deACLyY04cwP2n0zaKQjeibVqX59RYORMbgXs//GmxN3/OidspfqB1hJadi3bkRmW7
XZc+SjDAZrj5Yu/Hm9Mxnt6Kv6raom1mHxG5XpwkcR0AHH/15qIs1XvghL49P7254juIWsZeqsdLdxt5UXpwFhT7KG6ph6NAuVZv
tCaBZR2f0zLC3U0U3c7OwrFH/UKPcS+u4+123e0itJPrtxvANN5u3F/XSxMH9R+OjE+p6/oHW4237/e7cUzj+FPWZy/auF6dLhaO
M7RFXX5Q2l+vjtwHR+hJLiqEFp1Old6Qo14sfhxnHIjSQ0MtkeN2mVuWsprchV6ft4lof1LPi2P9468WCzuvb9Fm4yXn7Xr5u2l3
AIZCfM7nQ3jJr4HvATysV6tFEd3iWhedNnpwOV2aysoJVFGdD9fkmiTX6xllBL8KjLoWul7GN2qt36mLfvSvRhFcdUP/1HpdJZWR
HfxVJuqPuMWRK3uPQN/xQ/USpHV9i7H8UxVaHgZ+UZfAUID1eum62BCBx3t4SdM0SRJwAIvLIThH5S0ta8MocRLLqTsl8JKFyI/A
JK2KvKouYYizFsbnk0b43v1u3PVAOmaXyzXPrudrkhYY1TU8tI1t7G422816s/514yHAxSrM7pfwcqWR5xnI6/XFtG0cIeeqKG5u
6n8PsOuFBI8XQrMizyo1Uy08o/ADaRjtDtpax6MG/egE2fUYXjDul0xVc+xGtawu+9R1XSZmp90JvhvQv1+OMLwf7/d7odEw+b9g
em53BD27lACxj2F4J8dLluWVSYPz/8Ck44+HDej4e6R5vWfg8sIUpgD2Zh9dRxVuiTH+sQEe8PDx93RCFwKzHN9Yk3ffb87UqiiT
5LMf7+ZD6ThZ7O9ZGIZ5RsMU7TbvdvHqsufjFRi2vfsZD5UAfe8El+wQHFChMMvw70bbejN40jhW6nC+29ljODrOwj+iakEYXrCi
0Mw2nhAAT6cTCzrHwc9uN2nA1Q/6IsBRZkF4z02tLS0fp9ObOfluCHA+pgep7fgrdFaA6gTB/aJVWmc3P9F4v+kH4Mff/fwo2f14
PL4ej9fj+VJfea7mOO/247nHr8GLseN+v38+X8+X8g/St7maOgoAAA==
EOF
            ;;
        2:64) cat <<'EOF'   # white, 64 x 64 pixels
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
zfYsXhIUAAA=
EOF
            ;;
        2:84) cat <<'EOF'   # white, 84 x 84 pixels
H4sIAAAAAAAC/52ZSZeiSLTH936K3LtgnpaVlZpKkmIKKrBDcGBwAEWET//+N8LMqu5+57xzXlSbGqI/7nxv2Kb6osov0ouuDmTF
fJE1hT8UCXvtRVZVPOg9bSDLeFZ1vMYXLOwlvGbfEflexmdlCw98TwNPwjV6iPqLZJoDWZRe2GcUle4xkCzwJBkP+ryM69iLYJtg
aBKuS+DSd+m6yK5LJt7T6T1cN/k1yQBXtQaSbuDzFuNJ4PHP4WE9rxsWPmvi+7iHqvHPG/RQ2J7xdXxGo/uIuD99lq7pfG/we0ka
9FbNAfuurmIP/VWV6UPXJFXhe1PmLBXXFXzeFDlLkfmeeLCfJGt8TyySSSO7GwMmp4Y9HMT2Gt2b5HvuVXqN9xSL/MKvMz7pq/E9
46t8T3LQg+4nwj6KyK8rBt+T7vSeZHF5NPourknEwf0Ui8suGRQXfC/jfuRD2kNuCf6WROLDPyq+hxiRyKdsD/0k8cUyXqynNLA4
nEM7mVh4SBpn0X0Rb5JItkaskMzkV1F87klm9cU02bdF+rb01BxXRZNLjWdZhWaSwu5lkuDSwDS5TJLCtpIMCFAyF0R7QUwZOttI
6oslvsBPmsU2+IxBAogDxAYkNyy+0ekKXCcr1gDvkVQ6u4LwAc2S2RXEpqG+6CLf4BW4dMUc0NsWbsI2eE83XwyFbRDDGlIUVoEH
4FzEE9wiK/oA3kWgqSLbKCTVC0+uwWz2+fk5eR+NRmN6jOkv1usrPbB+0fr9+9ff6/dzTTY3WZZ3smHcYuV6tcJ3sGazGYNOJuN/
rdGf9coh/4G+vf3eWfJOkWPDMnaxcb0PZz/QJ3M6xQN/p+zlH5GhwK9fr/+LpIDerevcuM8tS9ldIak8m3yyNZhN3idTWmDZjuOy
V3QT9uAG+fWvxZBYikUSXgVLie+GEstzzpwN3l9JvA9nbDtuhOU702/ueOrwp9f/QAn5e2IZ86tlxLJg3SxYQv78hv4agWJDQDfK
sjSJ/Mh1HJsJ7rhu5JE57Nf/aE/QmaXMrpbythOUuyDH1m7CvA71R44zdTxn/JGU+eEQgOq7jm0zpOdHmQ+qPX79t+vfmJ/us7tw
nSjD+13YzYdP7QF1Qsfxvek0KQ77ACtZ+R6oH1hfH4tVUfsk6h/qN5L7aSYL8ac1vONpZ8x+oKH/4frO2C8B3a/X69VyufK/XP+L
sB+L5bFxyLajf+mO9a5Y19gQZvD+VRHmN3nyB+p+QFA7A/QQEHKxXH4tFl9fnPq1rMvp2HF+RP0D/YSPdpb1GQ+tq2XZ4v0PNII3
nKlXHkl9SLpeEvEJxd/FuvXHU/jrnwbFgoT2zlImV8GAq2z99vkDTRwvdKZJ+w0Fc/G1YKISEmt/YKKO/mnR97edochX4T6B5/E0
V3bvLOGRSwT1nGnVHY/AwlFrGOCLC7tY0B0W6+JjShH7+g9J39+uV9uA1yeGcL8J59CYvb2zxaDk7a6rT6Du99ysT5uCjM26QBQj
dEc/lYSY7+/ybmbIwnxmCVdyvjz+9ZthJ7Dph+97ntS3NRN1zZHf2oO6Wh8iQJmof0Mnygz1yZrFQ2FnwPk3qjz0PmzqO8ihROsf
NWNyOb9tiuflcn1IP6bO36IyQT+tyQ1Fb7ITLPh/dtu8/np9e0JdJ9w4mab2zFXMol/fbiL1F8v1/gBoaP+IyrWfGyP5bt0nN8GI
BWV+mz0VIO8jojbeBdDH6S/oH/cv1+ug8KbOBiXi9btAgfl2lUfw09WWBXkj3ObX2dNLDOoB2pCkJ+an9WqxWIHNzUCeCoLCt6cJ
oKMnlL79ptxtQx7GM124XoRdvJsBSOsJTUJJ66H+saBUDVZfq2C5CJY8AhaQ9Liyp5FnTycw2xP6NrHC2FAsJKkQ63D+7pMLyqCe
F20jTes7ctSByfoVBF+rPZUAP0rr9rg/QkwvsslVP9VkDt/A+fNYEOYmnuIJD6dPDt2cOZSt8hDsF0GxWB3W60Mtapqmqt3p4NgO
QclVPEd/X41XGaX5dhMsZ2jM4/m3QQnqc6iqYnYRMVV0kOwAaLGvNdME1DTNvkbhjhymP+USueqqzBVkPYqeEgvyfAfo5xM6I+g2
wpdNnRYIplo/TutlcWz7niQ/dpDVQ9El6Og3Z769o0LvroKyk63dTpB3u/j9u5nMZlxSUzOHEKs7pHnRQbrTGibAOpI1QFd9B8Uc
7YATqUQhRGeyZVxhVurU1/n7NzO+ovQR1ARUrYsgioJVbQJKIV/09G5XFCc14upPJ0/mRLYUzBGWTFBlKF/vz7I/i3dXgkYZQSFn
I4q3Ru0APa6XwR6Kd8MhNGiLnqAuda63V+b/mWVKze0qX4G43mVDluMf5v1O0C2HmkO02qhRJYIu1vugaGvcp2z7U59QIyPoO2/Q
V7Nv21bUb9cdzDkWdf02Y0y6hTJIkKYhOcrUcJ5oqqbsTLUNFkikA2UD8uFQqylBUVTsCQXV+0TUkIHHR9+IVRJ5Hys/8m17xuXE
HJc4YQhor5l9155OZVpKmvo4LCmT9tRf94fDsc9cx/Uc157a5P/3ua5RrWzbEh9CRvN+Zs850xikTuhFmtoibiinVkHZIWUZdLUu
KAUORdHlrktQZ2pPKEu3ptqfyrIt0MUBXT2pHzvGNAZb15sTtKfihzQtShjruF98rVZU9GEB/NfmnotG7rqAjpA6NyhzPJRdgXKz
XlEPQuVBpcgUBVBlkLqeFwJaP/pHS0Y8tegs+zVqFbXrfXE8BIe29AnqeOQqpCNpj0ir1ROJURyPwZqRU0AVeD/x3LknaR1aFIof
agosdToeUAF5Z13Bsof2FHkuhqyQQvX9bWaqzE8nFR3jIWlDsz/BSMEK0DuFVBKiTIsw0elYUJ06nHpISuV6TUot1gGM2tWAoutG
ZNT337GpPmAk9dEjlXscwgRBQBxC2PsdMaUMIii2kTroTu0UUBjhdDwVUAjSfi3XlAV9l3hYjg+jIlQvEBBQTULA1KfysKqHgtkG
KMWUCggpBtXVtiOtAS3VFq+7U4A8DYLl1wrPJxVQ5n4kgD16Fammt6opwWDUgBdf61Y9BRjFgKSQihDTMSp/3TLqvkVphU7tPoCV
iv2C8rVV+xT3Dl0qVfZorKOjPU7kHnTf1XqFDrQMiiBYrSqD1iAKCSppJB+gQWuqmqkhaMvTo90Xewh6fGhSGroeoB6g7y789DgG
IFFHX/IpgTrkeplahg5oCKiHCo9IbSmUSlUbCsIQMdM+DquihO9PD63PI0Se53ioKpMM2pPeiPqvjy/f5ym1XK1WX8HQMgxr4Eew
VKMjOHqEFaKi6k2CdlWJuNpT9p96ra/g/pCMigLYaNTPi/2K1jpIKZkR+jDEYikJlmUNPAq/Sue9CD4/5HktSiJaVpWn6zWoDFpH
keeTs1zb0dV9wfo5/L0/lBjucOtgRYPtR6BbljDwMOKHZ1QpFbFaBIcyTS6XrGqaqsqSKFofqEarUkeHAYpV197oh+WRUrpsa4TA
UBie9rjDHu6iEpCbgGLm8zJ4CvPEEarmUZqn27yqqjyjIxBin6BSuon8kOxqX6SgoExpNd4WEaP9sUA8rxf+AgeF1CRJ3TARJdVU
JXS5PE0vVZrnVV7meZqkWIcTYkzKIXbkhYjAXkP2nVryQt8/4AoSyHwgrBELNCnWOEgAGlVip0ldSZgLWmh5KGkVeFSH9NR1klQl
oIaA+pCvf6i9qbeI1seR5i/EHSywXvDxM0BIeU4YZQ3aSFcmCazZUfD37YOK4aNtyrzsoH6d0snNj7zEJFbfCSal6pHN3kxClFVO
jQjqhpvk0qhqk0Rp2agaG0vgNxVVs0N2lzUGjSYlv6FtVIDiZkhSRAC5fU1jPB1qaFL8oIAFlGwKCSU1x+hUUt2hFKRx7Xg61R1K
bd1JXZNnCR0y/U57EJTlNBVTVDz/eZB5jnQlQTH2JnkuikmUpMf6REoVfBFUarAQuJdsS2ZNkHst1cmCQSmYVj6balF7qPrj5DWI
EPwe1M8quCKHpAC1J3LSiWpMRwtQqakoGiKMgUFwYmWyoJLO+y1mRWqQS3b4WLmAIqOhfnauku0lr6mboKmW5fEIas+QTSNCfxyy
EaxIygIlly8KLHRiKsZInCU70exXI+Z9bwubZuftNitRnNqWgqquKvzhzAozhQjodptE9aloqaBjbOOxD2+iUzB3kfqL2n4dhDjw
udtkW1222zSvKDzBREaVeH3k1KoiaE6iRqIGN4GH/oEA6Wpq+9R5yP3rYPGx90cjBnXI+xUEyatLWVUoJcgnxH1dlXXzLWqTb5Fu
kUQza48YLunUHRxAWlHnwdy9XKLGgDlC5SfoJqku5+0lyyjp4ZMyTRkVq2HFpRGbKskzSCoM9RzFi/IoWAXsPE+nT/QzNLRjOWZQ
6hKb7eZCtSmjrL9Ul5xeXfC6qSFu81xpCrtXw2GFuQTZie7FSh+odPpEU1kW6sfrE4rWmyRAZZcs3Z4vGXB1zhZExT04tYKnzrfr
+T6UgtWBhhl0MfSFwz7NDylia7Xcm/nrHyii/1wBl23xL7ucIfMlzy4XZosLg4pVg7vSqGsoDYKOhg+kGmKAzbBaf6RxGa32CYX7
N9usuVRnipptxqybEzS/kIhEhaOaKhMFTGD3O2ZojSJKZTElsIX5szVL9tseQSmmIpIU/s8SQM+An8/nC/4xIYkqIltrQJW7QUxZ
evRsPR61OCQopB0Op/xHt8HGI2i4gXwX8Ej/Mz04laAic75EQSWiq8EAkLV78NW2VdnrjGkK9egvqEsVFTbdPnFbLuslI0mBY3lK
6W8ohmUwKETsWLHC4Fs3pL4pfAs6GiQRjXNemCHit+QpJiToFwoybk6J0pQObwxKospUU5mggB5LVYC3hMvoR1LmKc9L0Oi2ROWK
k6jwHIsnSZdIUFANRXlK2n1rz6ApAkAwnfEPdEOeQke7keeBQ0iR6vRcUVBBc12XJJXQlqxAWOUuSx20f6p/LGofogopxkyOHUQJ
jbMAo0glW0ajf8ymFagIekB1IPHHQJAqxp2gXfcUFXN65+eCoE3tOYZ3LmkSOhHNMxvUtS2C6EJxQP8xMSn8JekJ1Q1Zge4MysKJ
QYtDH6yGwnYymYf2+AmNcD5xEFXbTcS8wwIUVatiEUX661xW3USM3hlUxJRMkUrQw1HdJ0MVk9s8ttkPxINN+ge64dCMhT3WhUnK
RdUlE97/huqixEMfdg1qdV0NE3s+C7+hOETSD3PQf7uNUKpzagAZ2fLcUO5jkaewhg2Zk0PJrqKI6aTD+UytF+YQ5zY73IVTohLU
JqhD534UAArVc5oh6c+XJ/TpKQGjJwkqKxjr6RByv+5u11taa74viOOJ7czj+ZwCYOCngOKQbLvxs/4hCLI0Exti5iwAJB3lA1AZ
Jxr5DrRM5zpsdnccd/Xkoxkm46kTxnHo4PQyHvhJZLsEdWLUv0uVYRDBMJI3DaIfNZksK5m6hHqE0RMl6m5wu97pIEZ5oI9yQXdJ
0M0mRFRNJoMQUJyPHBopNrApBN1QxF4aStktpD1XlE8aMYknfxsWpxuccK66H5jDZjoGFARAp9MBBgmHQXFGo8afURBk9JIqdpKc
YduGctTUMc/fv6EgxgSVr/JYNc3teGzTb3HbmEOjhH4fgfdR/6jsJbSizXmb5JeE2iyDipJ50w2Fqc0lvO/i626n3G9TaTjcjAAN
Y+gPo445FHGKidrdUNnbEnSzBRQmTTYZFQCqpkMUYSS+zAxLVPZTh3K9TVFK52MkabiJQxjVnhDUJigdk0KaUs6MCX9lDTmNdayG
1amhqQvKEFhITMwdnRmvu3Fl6g7Un5P3Y9KfS+oSNA7dDeso6K1nwlfMFtQBEVRiI5rqUIDOkx2XlEFlQMfuxR5P4CcgEVTfUJLU
jTehl13QpDAvfjdA6t00EEDOrjO1oTV7vVN4xiDSj0WIhvl4/DqdjkhSGBXhP3cG6M4uk9SJz0lIBRDuT1AEEU3MwDyodKlTob31
+a7M54h5SBqTSe93m/0fp9HE2cQxhhI3jrYDVBKbLww/aIGwNboW/BjDS3R0YDdBfUHioqCMJje09ngXx7sZlAWd/ofQdAJJY65+
HCYD6/+x9P/j+uB/AMDTkiK4HwAA
EOF
            ;;
        2:104) cat <<'EOF'   # white, 104 x 104 pixels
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
De1n8Ojfs//zGwv/D0V0p1V+LgAA
EOF
            ;;
        3:40) cat <<'EOF'   # dj, 40 x 40 pixels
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
EOF
            ;;
        3:64) cat <<'EOF'   # dj, 64 x 64 pixels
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
lEUgX3AEoCKQ/gdce+rXmxMAAA==
EOF
            ;;
        3:84) cat <<'EOF'   # dj, 84 x 84 pixels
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
EOF
            ;;
        3:104) cat <<'EOF'   # dj, 104 x 104 pixels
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
LgAA
EOF
            ;;
    esac
}
WIZARD_ART_NAMES=(laptop ak white dj)
WIZARD_ART_SIZES=(40 64 84 104)   # smallest first
# END WIZARD ART

# --demo: the same screen with made-up tasks (one for each chosen app), so you can watch the animation without installing anything
demo_setup() {
    local id label i
    for id in "${SELECTED[@]}"; do
        label="${APP_NAME[$id]}"
        next_task "$label"
        log_warning "Installing $label..."
        for i in 1 2 3 4; do
            printf 'Reading package lists... %d%%\n' $(( i * 25 ))
            sleep "${DEMO_DELAY:-0.4}"
        done
        log_success "$label: done!"
    done
}

# ----------------------------------------------------------------------------
# Summary, Ctrl+C handling and start-up checks
# ----------------------------------------------------------------------------

print_summary() {
    local step skipped
    echo
    if (( ${#FAILED_STEPS[@]} > 0 )); then
        printf '\e[91m%s\e[0m\n' "${#FAILED_STEPS[@]} step(s) failed even after $MAX_ATTEMPTS attempts:"
        for step in "${FAILED_STEPS[@]}"; do
            printf '\e[91m  - %s\e[0m\n' "$step"
        done
        printf '\e[91m%s\e[0m\n' "Details are in $ERROR_LOG"
    elif (( INTERRUPTED == 0 )); then
        log_success "All steps finished successfully!"
    fi
    if (( ${#RECOVERED_STEPS[@]} > 0 )); then
        log_warning "${#RECOVERED_STEPS[@]} step(s) failed at first but worked on the second attempt:"
        for step in "${RECOVERED_STEPS[@]}"; do
            log_warning "  - $step"
        done
    fi
    if (( ${#SKIPPED_APPS[@]} > 0 )); then
        printf -v skipped '%s, ' "${SKIPPED_APPS[@]}"
        log_warning "${#SKIPPED_APPS[@]} app(s) were already installed and skipped: ${skipped%, }"
    fi
    if (( UI_ACTIVE )); then
        log_warning "Everything the commands printed is saved in $OUTPUT_LOG"
    fi
    write_log INFO "Finished: ${#FAILED_STEPS[@]} step(s) failed, ${#RECOVERED_STEPS[@]} step(s) recovered on retry, ${#SKIPPED_APPS[@]} app(s) skipped (already installed)"
}

# Stop cleanly on Ctrl+C / kill instead of treating it as a failed step
on_interrupt() {
    menu_close                     # (when the menu is open: back to the normal screen first)
    INTERRUPTED=1
    echo
    log_error "Interrupted by the user${CURRENT_STEP:+ during: $CURRENT_STEP}"
    print_summary
    exit "$1"
}

# Stop right away if the script cannot do its job, instead of failing every step twice
check_tools() {
    if ! command -v apt > /dev/null 2>&1; then
        log_error "apt was not found. This script only supports Debian-based systems (Kali, Ubuntu, Debian...)."
        return 1
    fi
    if ! command -v sudo > /dev/null 2>&1; then
        log_error "sudo was not found. Please install sudo and run the script again."
        return 1
    fi
}

preflight_checks() {
    check_tools || return 1
    if [[ $EUID -ne 0 ]]; then
        log_warning "Checking sudo access..."
        if ! sudo -v; then
            log_error "Could not get sudo access, nothing was installed."
            return 1
        fi
    fi
}

# ----------------------------------------------------------------------------
# Choosing the apps: --include / --exclude, or the menu
# ----------------------------------------------------------------------------
declare -A WANT=()        # name -> 1 for every app that is chosen
declare -A EXCLUDED=()    # name -> 1 for every app that was named in --exclude
SELECTED=()               # the apps that will be installed, in install order
SELECTION_NOTES=()        # things the person should know about the selection
MENU_ACTIVE=0
MENU_STTY=""
MENU_ROWS_MIN=16
MENU_COLS_MIN=48

want_all() {
    local id
    for id in "${APP_IDS[@]}"; do WANT[$id]=1; done
}

# True if a person can answer questions: there is a terminal. Its keys and screen are used through /dev/tty, so
# the menu also works when stdin is a pipe ("curl ... | sudo bash") or the output goes to a file or tee.
have_terminal() {
    [[ -t 0 || -t 1 || -t 2 ]] && { : < /dev/tty; } 2> /dev/null
}

# True if the terminal is big enough (and smart enough) for the menu
menu_fits() {
    local size
    [[ -n $TERM && $TERM != dumb ]] || return 1
    size=$(stty size < /dev/tty 2> /dev/null)
    [[ -n $size ]] || return 1
    (( ${size% *} >= MENU_ROWS_MIN && ${size#* } >= MENU_COLS_MIN ))
}

# Plain questions, for a terminal the menu does not fit in (asked and answered on /dev/tty)
ask_for_apps() {
    local i answer word valid
    local -a words
    echo "Apps you can install:"
    for i in "${!APP_IDS[@]}"; do
        printf '  %2d) %s\n' $(( i + 1 )) "${APP_NAME[${APP_IDS[i]}]}"
    done
    while :; do
        printf "Numbers of the apps to install (like: 2 5 7), 'all', or 'q' to quit: "
        IFS= read -r answer < /dev/tty || return 1
        answer="${answer,,}"
        read -ra words <<< "${answer//,/ }"        # split into words (read does not expand * or ?)
        case "${words[*]}" in
            ''|q|quit) return 1 ;;
            all) want_all; return 0 ;;
        esac
        valid=1
        WANT=()
        for word in "${words[@]}"; do
            if [[ $word =~ ^[0-9]{1,3}$ ]] && (( 10#$word >= 1 && 10#$word <= ${#APP_IDS[@]} )); then
                WANT[${APP_IDS[10#$word - 1]}]=1
            else
                echo "Not an app number: $word"
                valid=0
            fi
        done
        (( valid )) && return 0
    done
}

prompt_apps() {
    ask_for_apps > /dev/tty
}

# --- the menu ---------------------------------------------------------------
# A dialog box like the ones apt and dpkg show: blue backdrop, grey window with a shadow, a red title, the list
# in a blue box with a scroll bar and the buttons below. The wizard picture of this run stands on the left side
# of the window (when the terminal is wide enough and has 256 colours).
# Up/Down move, Enter or Space ticks a box (or presses a button), the first entry ticks everything, Apply goes
# on and Cancel quits. The cursor is MENU_CUR:  0 = "Select all", 1..n = the apps, n+1 = Apply, n+2 = Cancel.
MENU_CUR=0
MENU_TOP=0       # first list entry that is on screen
MENU_MSG=""      # a hint under the list
MENU_QUIT=0      # set by Ctrl+C
MENU_OUT=""      # one screen update, built here and written in one go
MENU_REPAINT=1   # 1: the next update also paints the picture (first one, and after the window was resized)
MENU_PICTURE=0   # 1: this terminal can show the picture
MENU_PIC_MIN=24  # smallest and biggest picture, in columns (it is half as many rows high)
MENU_PIC_MAX=64
MENU_LIST_PREF=70 # list width that still has room for the descriptions
MENU_LIST_MIN=40  # the picture is left out before the list gets narrower than this
MENU_LIST_MAX=70
MENU_INFO_MIN=20  # a narrower column of descriptions is hidden; the current one is shown under the list

MC_END=$'\e[0m'
MC_BACK=$'\e[0;97;44m'      # backdrop: white on blue
MC_WIN=$'\e[0;30;47m'       # window: black on grey
MC_BOLD=$'\e[0;1;30;47m'
MC_TITLE=$'\e[0;1;31;47m'   # red title and warnings
MC_LIGHT=$'\e[0;1;97;47m'   # border: top and left
MC_DARK=$'\e[0;30;47m'      # border: bottom and right
MC_LIST=$'\e[0;97;44m'      # list: white on blue
MC_TICK=$'\e[1;92m'         # (added to MC_LIST)
MC_PART=$'\e[1;93m'
MC_CUR=$'\e[0;1;97;41m'     # the line or button the cursor is on: white on red
MC_TRACK=$'\e[0;36;44m'
MC_SHADOW=$'\e[0;40m'

# True if the terminal shows line-drawing characters (bash is in a UTF-8 locale)
menu_unicode() { local glyph="│"; (( ${#glyph} == 1 )); }

# Line-drawing characters, or plain ASCII; and whether there is a picture
menu_style() {
    if menu_unicode; then
        BX_TL="┌" BX_TR="┐" BX_BL="└" BX_BR="┘" BX_H="─" BX_V="│" BX_LT="┤" BX_RT="├"
        SB_UP="↑" SB_DOWN="↓" SB_THUMB="█" SB_TRACK="▒"
    else
        BX_TL="+" BX_TR="+" BX_BL="+" BX_BR="+" BX_H="-" BX_V="|" BX_LT="|" BX_RT="|"
        SB_UP="^" SB_DOWN="v" SB_THUMB="#" SB_TRACK=":"
    fi
    MENU_PICTURE=0
    if menu_unicode && ui_art_ok; then
        MENU_PICTURE=1
        (( ART_PICKED )) || ui_pick_picture        # the animation shows the same picture afterwards
    fi
}

menu_open() {
    shopt -s globasciiranges 2> /dev/null   # so that [@-~] means the bytes @ to ~ (the end of a key sequence)
    MENU_STTY="$(stty -g < /dev/tty)"
    stty -echo -icanon < /dev/tty          # keys arrive one by one, nothing is echoed
    exec 3<> /dev/tty                      # fd 3: keys come in and the window is drawn here, whatever stdout is
    printf '\e[?1049h\e[?25l' >&3          # separate screen, no cursor
    MENU_ACTIVE=1
}

menu_close() {
    (( MENU_ACTIVE )) || return 0
    MENU_ACTIVE=0
    printf '\e[0m\e[H\e[2J\e[?25h\e[?1049l' >&3     # clear too: some terminals have no separate screen
    stty "$MENU_STTY" < /dev/tty 2> /dev/null
    exec 3>&-
}

# menu_key <seconds>   Sets KEY (up down left right pgup pgdn home end enter space quit all none other).
# Returns 1 when the terminal is gone and 2 when nothing was pressed in time.
menu_key() {
    local ch seq rc
    KEY=other
    IFS= read -rsn1 -t "$1" -u 3 ch
    rc=$?
    (( rc > 128 )) && return 2
    (( rc == 0 )) || return 1
    case $ch in
        ''|$'\r'|$'\n') KEY=enter ;;
        ' ')            KEY=space ;;
        q|Q|$'\003')    KEY=quit ;;
        a|A)            KEY=all ;;
        n|N)            KEY=none ;;
        k)              KEY=up ;;
        j)              KEY=down ;;
        $'\e')
            if ! IFS= read -rsn1 -t 0.3 -u 3 ch; then KEY=quit; return 0; fi   # Esc on its own
            [[ $ch == '[' || $ch == O ]] || return 0
            seq=""
            while IFS= read -rsn1 -t 0.3 -u 3 ch; do       # up to the last byte of the key sequence
                seq+=$ch
                [[ $ch == [@-~] ]] && break
            done
            case $seq in
                A) KEY=up ;;      B) KEY=down ;;
                C) KEY=right ;;   D) KEY=left ;;
                H|1~) KEY=home ;; F|4~) KEY=end ;;
                5~) KEY=pgup ;;   6~) KEY=pgdn ;;
            esac ;;
    esac
    return 0
}

menu_at() { MENU_OUT+=$'\e['"$1;${2}H$3"; }      # menu_at <row> <column> <text>
menu_fit() { printf -v "$1" '%-*s' "$2" "${3:0:$2}"; }   # menu_fit <variable> <width> <text>   cut or pad

# The blue screen behind the window
menu_backdrop() {
    printf '%s\e[H\e[2J\e[1mLinux apps setup wizard%s' "$MC_BACK" "$MC_END" >&3
}

# menu_layout <rows> <columns>   Where everything goes:
#   ML_VH list lines, ML_CH x ML_WI inside of the window, ML_WT/ML_WL its top left corner,
#   ML_N width of the picture (0: none), ML_RC/ML_LW column and width of the part with the list
menu_layout() {
    local rows=$1 cols=$2 pic room
    ML_VH=$(( ${#APP_IDS[@]} + 1 )); (( ML_VH > rows - 12 )) && ML_VH=$(( rows - 12 ))
    ML_CH=$(( ML_VH + 8 ))
    ML_N=0
    if (( MENU_PICTURE )); then
        # leave room for the descriptions if the picture still fits then, else give it what they do not need
        for room in $(( cols - 10 - MENU_LIST_PREF )) $(( cols - 10 - MENU_LIST_MIN )); do
            pic=$(( 2 * ML_CH )); (( pic > MENU_PIC_MAX )) && pic=$MENU_PIC_MAX
            (( pic > room )) && pic=$room
            pic=$(( pic - pic % 2 ))
            (( pic >= MENU_PIC_MIN )) && { ML_N=$pic; break; }
        done
    fi
    if (( ML_N )); then ML_LW=$(( cols - 10 - ML_N )); else ML_LW=$(( cols - 8 )); fi
    (( ML_LW > MENU_LIST_MAX )) && ML_LW=$MENU_LIST_MAX
    if (( ML_N )); then ML_WI=$(( ML_N + ML_LW + 4 )); else ML_WI=$(( ML_LW + 2 )); fi
    ML_WL=$(( (cols - ML_WI - 2) / 2 + 1 ))
    ML_WT=$(( (rows - ML_CH - 3) / 2 + 1 )); (( ML_WT < 2 )) && ML_WT=2
    ML_RC=$(( ML_WL + (ML_N ? ML_N + 4 : 2) ))
}

# The grey window: border, title and shadow
menu_draw_window() {
    local wl=$ML_WL wt=$ML_WT wi=$ML_WI row first fill hr title left i
    first=$(( wl + 1 ))
    (( MENU_REPAINT == 0 && ML_N > 0 )) && first=$(( ML_RC - 1 ))     # leave the picture where it is
    printf -v fill '%*s' $(( wl + wi + 1 - first )) ''
    for (( i = 1; i <= ML_CH + 1; i++ )); do
        row=$(( wt + i ))
        if (( i <= ML_CH )); then
            menu_at "$row" "$wl" "${MC_LIGHT}${BX_V}"
            menu_at "$row" "$first" "${MC_WIN}${fill}"
            menu_at "$row" $(( wl + wi + 1 )) "${MC_DARK}${BX_V}"
        fi
        menu_at "$row" $(( wl + wi + 2 )) "${MC_SHADOW}  "
    done
    printf -v hr '%*s' "$wi" ''; hr=${hr// /$BX_H}
    title=" Linux apps setup wizard v$VERSION "
    title=${title:0:wi - 4}
    left=$(( (wi - ${#title} - 2) / 2 ))
    menu_at "$wt" "$wl" "${MC_LIGHT}${BX_TL}${hr:0:left}${BX_LT}${MC_TITLE}${title}${MC_LIGHT}${BX_RT}"
    MENU_OUT+="${hr:0:wi - left - ${#title} - 2}${MC_DARK}${BX_TR}"
    menu_at $(( wt + ML_CH + 1 )) "$wl" "${MC_LIGHT}${BX_BL}${MC_DARK}${hr}${BX_BR}${MC_SHADOW}  "
    printf -v fill '%*s' $(( wi + 2 )) ''
    menu_at $(( wt + ML_CH + 2 )) $(( wl + 2 )) "${MC_SHADOW}${fill}"
}

# The question above the list, the count and the buttons below it
menu_draw_texts() {
    local n=${#APP_IDS[@]} rc=$ML_RC lw=$ML_LW row line col btn_a=$MC_BOLD btn_c=$MC_BOLD
    menu_fit line "$lw" "Which apps should be installed?"
    menu_at $(( ML_WT + 2 )) "$rc" "${MC_BOLD}${line}"
    line="Arrows move  Space tick  a all  n none  q quit"
    (( ${#line} > lw )) && line="Space tick  a all  n none  q quit"
    menu_fit line "$lw" "$line"
    menu_at $(( ML_WT + 3 )) "$rc" "${MC_WIN}${line}"
    row=$(( ML_WT + ML_VH + 5 ))
    line="$ML_TICKED of $n selected"
    col=$(( rc + ${#line} + 3 ))
    menu_at "$row" "$rc" "${MC_WIN}${line}"
    [[ -n $MENU_MSG ]] && menu_at "$row" "$col" "${MC_TITLE}${MENU_MSG}"
    if (( ML_NOINFO && MENU_CUR >= 1 && MENU_CUR <= n )); then      # the description the list has no room for
        line=${APP_INFO[${APP_IDS[MENU_CUR - 1]}]}
        menu_at $(( row + 1 )) "$rc" "${MC_WIN}${line:0:lw}"
    fi
    (( MENU_CUR == n + 1 )) && btn_a=$MC_CUR
    (( MENU_CUR == n + 2 )) && btn_c=$MC_CUR
    row=$(( ML_WT + ML_VH + 7 ))
    col=$(( rc + (lw - 25) / 2 ))                       # 25 = both buttons and the gap between them
    menu_at "$row" "$col" "${btn_a}< Apply >"
    menu_at "$row" $(( col + 15 )) "${btn_c}< Cancel >"
}

# The list in its blue box, with a scroll bar when it does not fit
menu_draw_list() {
    local n=${#APP_IDS[@]} rc=$ML_RC vh=$ML_VH lb=$ML_LW scroll=0 i k id label info box line row info_w
    local thumb=1 thumb_at=1 mark
    (( n + 1 > vh )) && scroll=1 && lb=$(( ML_LW - 2 ))
    info_w=$(( lb - 8 - ML_NAMEW )); ML_NOINFO=0
    (( info_w < MENU_INFO_MIN )) && info_w=0 && ML_NOINFO=1
    if (( scroll && vh > 2 )); then                     # size and place of the thumb, between the two arrows
        thumb=$(( (vh - 2) * vh / (n + 1) )); (( thumb < 1 )) && thumb=1
        thumb_at=$(( 1 + (vh - 2 - thumb) * MENU_TOP / (n + 1 - vh) ))
    fi
    for (( k = 0; k < vh; k++ )); do
        i=$(( MENU_TOP + k )); row=$(( ML_WT + 5 + k ))
        if (( i == 0 )); then
            label="Select all"; info=""
            if (( ML_TICKED == n )); then box="[*]"; elif (( ML_TICKED == 0 )); then box="[ ]"; else box="[-]"; fi
        else
            id=${APP_IDS[i - 1]}; label=${APP_NAME[$id]}; info=${APP_INFO[$id]}
            if [[ -n ${WANT[$id]:-} ]]; then box="[*]"; else box="[ ]"; fi
        fi
        printf -v line ' %s %-*s  %-*s' "$box" "$ML_NAMEW" "$label" "$info_w" "${info:0:info_w}"
        menu_fit line "$lb" "$line"
        if (( i == MENU_CUR )); then
            line="${MC_CUR}${line}"
        else
            line="${line/'[*]'/${MC_TICK}[*]${MC_LIST}}"
            line="${MC_LIST}${line/'[-]'/${MC_PART}[-]${MC_LIST}}"
        fi
        menu_at "$row" "$rc" "$line"
        (( scroll )) || continue
        mark="${MC_TRACK}${SB_TRACK}"
        (( k >= thumb_at && k < thumb_at + thumb )) && mark="${MC_LIST}${SB_THUMB}"
        (( k == 0 )) && mark="${MC_LIST}${SB_UP}"
        (( k == vh - 1 )) && mark="${MC_LIST}${SB_DOWN}"
        menu_at "$row" $(( rc + lb + 1 )) "$mark"
    done
}

# The picture, in the middle of the left side of the window
menu_draw_picture() {
    local r row=$(( ML_WT + 1 + (ML_CH - ML_N / 2) / 2 ))
    for (( r = 0; r < ML_N / 2; r++ )); do
        menu_at $(( row + r )) $(( ML_WL + 2 )) "${ART_ROWS[r]}"
    done
}

# menu_draw <rows> <columns>   Draws the whole window in one write.
menu_draw() {
    local rows=$1 cols=$2 n=${#APP_IDS[@]} id
    if (( rows < MENU_ROWS_MIN || cols < MENU_COLS_MIN )); then
        printf '%s\e[H\e[2JThis window is too small for the menu.\e[2HPlease make it bigger.%s' "$MC_BACK" "$MC_END" >&3
        return
    fi
    ML_TICKED=0; ML_NAMEW=0
    for id in "${APP_IDS[@]}"; do
        [[ -n ${WANT[$id]:-} ]] && ML_TICKED=$(( ML_TICKED + 1 ))
        (( ${#APP_NAME[$id]} > ML_NAMEW )) && ML_NAMEW=${#APP_NAME[$id]}
    done
    menu_layout "$rows" "$cols"
    if (( ML_N )); then
        ui_art_set "$ML_N"
        ui_load_art || { MENU_PICTURE=0; menu_layout "$rows" "$cols"; }   # a picture that cannot be read: none
    fi
    # keep the cursor inside the visible part of the list
    if (( MENU_CUR <= n )); then
        (( MENU_CUR < MENU_TOP )) && MENU_TOP=$MENU_CUR
        (( MENU_CUR >= MENU_TOP + ML_VH )) && MENU_TOP=$(( MENU_CUR - ML_VH + 1 ))
    fi
    (( MENU_TOP > n + 1 - ML_VH )) && MENU_TOP=$(( n + 1 - ML_VH ))
    (( MENU_TOP < 0 )) && MENU_TOP=0

    MENU_OUT=""
    menu_draw_window
    menu_draw_list
    menu_draw_texts
    (( ML_N && MENU_REPAINT )) && menu_draw_picture
    printf '%s%s' "$MENU_OUT" "$MC_END" >&3
    MENU_REPAINT=0
}

# menu_run   Returns 0 after "Apply" (WANT holds the choice) and 1 after "Cancel".
menu_run() {
    local n=${#APP_IDS[@]} size last_size="" dirty=1 rc=0 id ticked
    MENU_CUR=0; MENU_TOP=0; MENU_MSG=""; MENU_QUIT=0
    menu_style
    trap 'MENU_QUIT=1' INT                   # Ctrl+C in the menu is the same as Cancel
    trap '' TSTP                             # Ctrl+Z would leave the screen in a mess
    menu_open
    while :; do
        (( MENU_QUIT )) && { rc=1; break; }
        size=$(stty size < /dev/tty 2> /dev/null)
        [[ -n $size ]] || { rc=1; break; }
        if [[ $size != "$last_size" ]]; then
            last_size=$size; dirty=1; MENU_REPAINT=1
            menu_backdrop                                   # the window was resized: start from a clean screen
        fi
        (( dirty )) && menu_draw "${size% *}" "${size#* }"
        dirty=0
        menu_key 0.5
        case $? in 1) rc=1; break ;; 2) continue ;; esac
        # while the window is too small nothing of the menu shows, so only quitting works
        (( ${size% *} < MENU_ROWS_MIN || ${size#* } < MENU_COLS_MIN )) && [[ $KEY != quit ]] && continue
        dirty=1
        ticked=0
        for id in "${APP_IDS[@]}"; do [[ -n ${WANT[$id]:-} ]] && ticked=$(( ticked + 1 )); done
        MENU_MSG=""
        case $KEY in
            up)    (( MENU_CUR > 0 )) && MENU_CUR=$(( MENU_CUR - 1 )) ;;
            down)  (( MENU_CUR < n + 2 )) && MENU_CUR=$(( MENU_CUR + 1 )) ;;
            left)  (( MENU_CUR > n + 1 )) && MENU_CUR=$(( MENU_CUR - 1 )) ;;
            right) (( MENU_CUR > n && MENU_CUR < n + 2 )) && MENU_CUR=$(( MENU_CUR + 1 )) ;;
            pgup)  MENU_CUR=$(( MENU_CUR > 10 ? MENU_CUR - 10 : 0 )) ;;
            pgdn)  MENU_CUR=$(( MENU_CUR + 10 > n + 2 ? n + 2 : MENU_CUR + 10 )) ;;
            home)  MENU_CUR=0 ;;
            end)   MENU_CUR=$(( n + 2 )) ;;
            all)   want_all ;;
            none)  WANT=() ;;
            quit)  rc=1; break ;;
            enter|space)
                if (( MENU_CUR == 0 )); then
                    if (( ticked == n )); then WANT=(); else want_all; fi
                elif (( MENU_CUR <= n )); then
                    id=${APP_IDS[MENU_CUR - 1]}
                    if [[ -n ${WANT[$id]:-} ]]; then unset "WANT[$id]"; else WANT[$id]=1; fi
                elif (( MENU_CUR == n + 2 )); then
                    rc=1; break
                elif (( ticked == 0 )); then
                    MENU_MSG="Nothing selected."
                else
                    break
                fi ;;
        esac
    done
    menu_close
    trap 'on_interrupt 130' INT
    trap - TSTP
    return "$rc"
}

# --- what gets installed -----------------------------------------------------

# The app that has to be there for this app to work
needs_app() {
    case "$1" in
        assetfinder) echo go ;;
        ecc)         echo claude-code ;;
    esac
}

needed_app_present() {
    case "$1" in
        go)          is_installed golang-go go ;;
        claude-code) find_claude > /dev/null ;;
        *)           return 1 ;;
    esac
}

# An app that was chosen without the app it needs gets that app added (unless the person excluded it)
add_needed_apps() {
    local id need
    for id in "${APP_IDS[@]}"; do
        [[ -n ${WANT[$id]:-} ]] || continue
        need="$(needs_app "$id")"
        [[ -n $need && -z ${WANT[$need]:-} ]] || continue
        needed_app_present "$need" && continue
        if [[ -n ${EXCLUDED[$need]:-} ]]; then
            SELECTION_NOTES+=("${APP_NAME[$id]} needs ${APP_NAME[$need]}, which is excluded and not installed, so ${APP_NAME[$id]} will be skipped.")
            continue
        fi
        WANT[$need]=1
        SELECTION_NOTES+=("${APP_NAME[$id]} needs ${APP_NAME[$need]}, so ${APP_NAME[$need]} was added.")
    done
}

# Works out SELECTED from the command line, or from the menu when nothing was chosen on the command line.
# Returns 0 when there is something to install, 1 when the person cancelled and 2 when nothing is left.
choose_apps() {
    local id
    if (( INCLUDE_GIVEN )); then
        for id in "${INCLUDE_IDS[@]}"; do WANT[$id]=1; done
    elif (( ASSUME_ALL || EXCLUDE_GIVEN )); then
        want_all
    elif have_terminal; then
        if menu_fits; then menu_run; else prompt_apps; fi || return 1
    else
        echo "There is no terminal to ask in, so everything is installed. (See --help to choose apps.)" >&2
        want_all
    fi
    for id in "${EXCLUDE_IDS[@]}"; do
        unset "WANT[$id]"
        EXCLUDED[$id]=1
    done
    add_needed_apps
    for id in "${APP_IDS[@]}"; do
        [[ -n ${WANT[$id]:-} ]] || continue
        if ! declare -F "app_${id//-/_}" > /dev/null; then
            echo "Internal error: there is no install function for \"$id\"." >&2
            return 2
        fi
        SELECTED+=("$id")
    done
    if (( ${#SELECTED[@]} == 0 )); then
        echo "No apps are left to install. Run with --list to see the app names." >&2
        return 2
    fi
}

# What was chosen, one app per line (--dry-run)
print_selection() {
    local id note
    printf 'Would install %d app(s):\n' "${#SELECTED[@]}"
    for id in "${SELECTED[@]}"; do
        printf '  %-15s %s\n' "$id" "${APP_NAME[$id]}"
    done
    for note in "${SELECTION_NOTES[@]}"; do
        printf 'Note: %s\n' "$note"
    done
}

# Says what is about to be installed (in the output panel, so it is also in the logs)
announce_selection() {
    local id note names=()
    for id in "${SELECTED[@]}"; do names+=("${APP_NAME[$id]}"); done
    printf -v names '%s, ' "${names[@]}"
    log_warning "Installing ${#SELECTED[@]} app(s): ${names%, }"
    for note in "${SELECTION_NOTES[@]}"; do log_warning "$note"; done
    write_log INFO "Selected apps: ${SELECTED[*]}"
}

# ----------------------------------------------------------------------------
# Steps that need more than one command
# ----------------------------------------------------------------------------

add_brave_repo() {
    echo "deb [signed-by=$BRAVE_KEYRING] https://brave-browser-apt-release.s3.brave.com/ stable main" \
        | sudo tee /etc/apt/sources.list.d/brave-browser-release.list > /dev/null
}

install_brave() {
    # curl is needed to download the signing key
    command -v curl > /dev/null 2>&1 || apt_install "curl" curl || return 1

    if ! run_step "Downloading the Brave signing key" \
            sudo curl -fsSLo "$BRAVE_KEYRING" https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg; then
        sudo rm -f "$BRAVE_KEYRING"  # don't leave a broken key behind
        log_warning "Skipping Brave Browser because its signing key could not be downloaded."
        return 1
    fi

    run_step "Adding the Brave apt repository" add_brave_repo || return 1
    # A failed update is not fatal here, the install below may still work
    run_step "Updating package lists for Brave" sudo_apt update
    apt_install "Brave Browser" brave-browser
}

# Download and extract in one step, so a broken download is fetched again on retry
fetch_telegram() {
    wget "${WGET_OPTS[@]}" "https://telegram.org/dl/desktop/linux" -O telegram.tar.xz && tar -xf telegram.tar.xz
}

install_telegram() {
    if ! run_step "Downloading and extracting Telegram Desktop" fetch_telegram; then
        rm -f telegram.tar.xz  # don't leave a partial download behind
        return 1
    fi
}

unpack_rockyou() {
    if [[ -f "${ROCKYOU_GZ%.gz}" ]]; then
        log_warning "rockyou.txt is already unpacked."
        return 0
    fi
    sudo gunzip "$ROCKYOU_GZ"
}

# From gpg's colon listing: field 10 of the first "fpr" line after each "pub" line, one for every key
primary_fingerprints() {
    local want=0
    local -a field
    while IFS=: read -r -a field || (( ${#field[@]} )); do
        [[ ${field[0]} == pub ]] && want=1
        if [[ ${field[0]} == fpr ]] && (( want )); then printf '%s\n' "${field[9]}"; want=0; fi
    done
}

# True only if the key file holds exactly one key and that key has this fingerprint. (apt trusts
# every key in a signed-by file, so a file that has the right key plus another one must fail.)
# gpg gets a throw-away home directory, so it never writes into the home of whoever started the script.
key_has_fingerprint() {
    local keyfile="$1" fingerprint="$2" gpg_home fingerprints found=1
    gpg_home="$(mktemp -d)" || return 1
    # Only the fingerprint line right after each "pub" line: one per key, subkeys are not counted
    fingerprints="$(GNUPGHOME="$gpg_home" gpg --show-keys --with-colons "$keyfile" 2>/dev/null | primary_fingerprints)"
    [[ "$fingerprints" == "$fingerprint" ]] && found=0
    rm -rf "$gpg_home"
    return "$found"
}

write_apt_source() {   # write_apt_source list_file "deb line"
    echo "$2" | sudo tee "$1" > /dev/null
}

# install_from_anthropic_apt "Name" package key_url keyring_file source_list_file "deb line"
#   Anthropic publishes its apps in apt repositories (so "apt upgrade" keeps them current). The
#   key is downloaded to a temporary file and only copied into place (readable by apt, whatever
#   the umask) if it is exactly the one key with Anthropic's published fingerprint. A key that
#   is already in place is never touched by a download that fails.
install_from_anthropic_apt() {
    local name="$1" package="$2" key_url="$3" keyring="$4" list_file="$5" repo_line="$6" key_tmp

    # curl downloads the signing key and gpg checks it
    command -v curl > /dev/null 2>&1 || apt_install "curl" curl || return 1
    command -v gpg > /dev/null 2>&1 || apt_install "gnupg" gnupg || return 1

    key_tmp="$(mktemp)" || return 1
    if ! run_step "Downloading the $name signing key" \
            sudo curl -fsSL --connect-timeout 30 --max-time 120 -o "$key_tmp" "$key_url"; then
        rm -f "$key_tmp"
        log_warning "Skipping $name because its signing key could not be downloaded."
        return 1
    fi
    if ! key_has_fingerprint "$key_tmp" "$ANTHROPIC_KEY_FPR"; then
        rm -f "$key_tmp"
        FAILED_STEPS+=("Verifying the $name signing key")  # listed in the summary, like every failed step
        log_error "The $name signing key is not the single key with Anthropic's fingerprint ($ANTHROPIC_KEY_FPR), skipping $name."
        return 1
    fi
    if ! run_step "Installing the $name signing key" sudo install -m 0644 "$key_tmp" "$keyring"; then
        rm -f "$key_tmp"
        return 1
    fi
    rm -f "$key_tmp"

    run_step "Adding the $name apt repository" write_apt_source "$list_file" "$repo_line" || return 1
    # A failed update is not fatal here, the install below may still work
    run_step "Updating package lists for $name" sudo_apt update
    apt_install "$name" "$package"
}

# Claude Desktop (beta for Debian 12+ / Ubuntu 22.04+). Anthropic only builds it for amd64 and arm64.
install_claude_desktop() {
    local arch
    arch="$(dpkg --print-architecture)"
    if [[ "$arch" != "amd64" && "$arch" != "arm64" ]]; then
        log_warning "Skipping Claude Desktop because it is only built for amd64 and arm64 (this system is $arch)."
        return 1
    fi
    install_from_anthropic_apt "Claude Desktop" claude-desktop \
        https://downloads.claude.ai/claude-desktop/key.asc "$CLAUDE_DESKTOP_KEYRING" \
        /etc/apt/sources.list.d/claude-desktop.list \
        "deb [arch=amd64,arm64 signed-by=$CLAUDE_DESKTOP_KEYRING] https://downloads.claude.ai/claude-desktop/apt/stable stable main"
}

install_claude_code() {
    install_from_anthropic_apt "Claude Code" claude-code \
        https://downloads.claude.ai/keys/claude-code.asc "$CLAUDE_CODE_KEYRING" \
        /etc/apt/sources.list.d/claude-code.list \
        "deb [signed-by=$CLAUDE_CODE_KEYRING] https://downloads.claude.ai/claude-code/apt/stable stable main"
}

# Claude Code keeps its plugins in the home directory of the user who runs it. Under
# "sudo bash script" that is $SUDO_USER, not root, so the ECC plugin is set up as that user.
target_user() {
    if (( EUID == 0 )) && [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
        echo "$SUDO_USER"
    else
        id -un
    fi
}

# run_as_user command [args...]   (never waits for keyboard input)
run_as_user() {
    local user
    user="$(target_user)"
    if [[ "$user" == "$(id -un)" ]]; then
        "$@" < /dev/null
    else
        sudo -u "$user" -H "$@" < /dev/null
    fi
}

# Path of the user's claude command, or a failure if Claude Code is not installed. The native
# installer puts it in ~/.local/bin, which is not on root's PATH, so the usual places are tried.
find_claude() {
    local home candidate
    home="$(getent passwd "$(target_user)" | cut -d: -f6)"
    for candidate in "$(command -v claude 2>/dev/null)" "$home/.local/bin/claude" "$home/.claude/local/claude"; do
        if [[ -n "$candidate" && -x "$candidate" ]]; then
            echo "$candidate"
            return 0
        fi
    done
    return 1
}

# ecc_plugin_installed /path/to/claude
ecc_plugin_installed() {
    local plugins pattern="(^|[[:space:]])${ECC_PLUGIN}([[:space:]]|$)"
    plugins="$(run_as_user "$1" plugin list 2>/dev/null)" || return 1
    [[ $plugins =~ $pattern ]]
}

# Adds the ECC (everything-claude-code) plugin marketplace to Claude Code and installs the plugin (user scope).
# Both claude commands can be repeated without harm. Claude Code loads the plugin the next time it starts.
install_ecc_plugin() {
    local claude
    if ! claude="$(find_claude)"; then
        log_warning "Skipping the ECC plugin because Claude Code is not installed."
        return 1
    fi
    if ecc_plugin_installed "$claude"; then
        mark_skipped "ECC plugin for Claude Code"
        return 0
    fi

    # Claude Code clones the plugin marketplace with git
    command -v git > /dev/null 2>&1 || apt_install "git" git || return 1
    run_step "Adding the ECC plugin marketplace" run_as_user "$claude" plugin marketplace add "$ECC_MARKETPLACE_URL" || return 1
    run_step "Installing the ECC plugin" run_as_user "$claude" plugin install "$ECC_PLUGIN"
}

# ----------------------------------------------------------------------------
# The apps: one function per app (named app_<name>, see APP_TABLE at the top of the file)
# ----------------------------------------------------------------------------
# Every app is skipped (no download, no install) if it is already installed:
#   skip_if_installed "App name" <apt package or command name>... || <install steps>

# Update and upgrade the system
app_update() {
    log_warning "Updating and upgrading the system..."
    run_step "Updating package lists" sudo_apt update
    run_step -r fix_broken_deps "Upgrading installed packages" sudo_apt upgrade -y
}

# Download and install Google Chrome
app_chrome() {
    skip_if_installed "Google Chrome" google-chrome-stable google-chrome ||
        install_deb_from_url "Google Chrome" \
            "https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb" \
            google-chrome-stable_current_amd64.deb cleanup

    # Launch Google Chrome
    #log_warning "Launching Google Chrome..."
    #google-chrome
}

# Install Brave browser
app_brave() {
    skip_if_installed "Brave Browser" brave-browser || install_brave

    # Launch Brave browser
    #log_warning "Launching Brave browser..."
    #brave-browser
}

# Install Tor and the Tor Browser launcher (checked separately, either one can be missing)
app_tor() {
    skip_if_installed "Tor" tor || apt_install "Tor" tor
    skip_if_installed "Tor Browser launcher" torbrowser-launcher || apt_install "Tor Browser launcher" torbrowser-launcher
}

# Download and install Discord
app_discord() {
    skip_if_installed "Discord" discord ||
        install_deb_from_url "Discord" \
            "https://discord.com/api/download/stable?platform=linux&format=deb" \
            discord.deb
}

# Download and extract Telegram Desktop (installed from apt, or extracted next to the script)
app_telegram() {
    skip_if_installed "Telegram Desktop" telegram-desktop "$PWD/Telegram/Telegram" || install_telegram
}

# Download and install Obsidian Markdown editor
app_obsidian() {
    skip_if_installed "Obsidian Markdown editor" obsidian ||
        install_deb_from_url "Obsidian Markdown editor" \
            "https://github.com/obsidianmd/obsidian-releases/releases/download/v1.4.5/obsidian_1.4.5_amd64.deb" \
            obsidian.deb
}

# Download and install Sublime Text 3 (any installed Sublime Text counts, so Sublime Text 4 is never downgraded)
app_sublime() {
    skip_if_installed "Sublime Text" sublime-text subl ||
        install_deb_from_url "Sublime Text 3" \
            "https://download.sublimetext.com/sublime-text_build-3211_amd64.deb" \
            sublime-text.deb
}

# Download and install Terminator
app_terminator() {
    skip_if_installed "Terminator terminal" terminator || apt_install "Terminator terminal" terminator
}

# Installing Libreoffice
app_libreoffice() {
    skip_if_installed "LibreOffice" libreoffice soffice || apt_install "LibreOffice" libreoffice
}

# Download and install Flameshot
app_flameshot() {
    skip_if_installed "Flameshot" flameshot || apt_install "screenshot tool Flameshot" flameshot
}

# Unpacking rockyou.txt
app_rockyou() {
    run_step "Unpacking rockyou.txt" unpack_rockyou
}

# Installing Seclists
app_seclists() {
    skip_if_installed "SecLists" seclists "$SECLISTS_DIR" || apt_install "SecLists" seclists
}

# Installing Go (a Go that was installed some other way counts too)
app_go() {
    skip_if_installed "Go" golang-go go || apt_install "Go" golang-go
}

# Downloading and installing assetfinder (needs Go; also found in GOBIN / GOPATH)
app_assetfinder() {
    if command -v go > /dev/null 2>&1; then
        skip_if_installed "assetfinder" assetfinder "$(go_bin_dir)/assetfinder" ||
            run_step "Downloading and installing assetfinder" go install github.com/tomnomnom/assetfinder@latest
    else
        log_warning "Skipping assetfinder because Go is not available."
    fi
}

# Downloading and installing QBITorrent
app_qbittorrent() {
    skip_if_installed "QBITorrent" qbittorrent || apt_install "QBITorrent" qbittorrent
}

# Download and install Yandex Browser
app_yandex() {
    skip_if_installed "Yandex Browser" yandex-browser-stable yandex-browser ||
        install_deb_from_url "Yandex Browser" \
            "https://browser.yandex.com/download?os=linux&package=deb" \
            yandex-browser.deb cleanup
}

# Download and install the Claude Desktop app (from Anthropic's apt repository, so apt upgrade keeps it current)
app_claude_desktop() {
    skip_if_installed "Claude Desktop" claude-desktop || install_claude_desktop
}

# Install Claude Code (the ECC plugin needs it; a Claude Code installed some other way counts too)
app_claude_code() {
    if find_claude > /dev/null; then
        mark_skipped "Claude Code"
    else
        install_claude_code
    fi
}

# Add ECC (github.com/affaan-m/everything-claude-code) to Claude Code
app_ecc() {
    install_ecc_plugin
}

# Runs the install function of every chosen app; the progress bar has one step per app
install_selected_apps() {
    local id
    for id in "${SELECTED[@]}"; do
        next_task "${APP_NAME[$id]}"
        "app_${id//-/_}"
    done
}

# ----------------------------------------------------------------------------
# Setup
# ----------------------------------------------------------------------------
trap 'on_interrupt 130' INT
trap 'on_interrupt 143' TERM
trap 'trap "" INT TERM HUP; menu_close; ui_stop' EXIT    # puts the screen back, whatever way the script ends
trap 'exit 141' PIPE

(( DEMO || DRY_RUN )) || check_tools || exit 1     # before the menu, so nobody picks apps that cannot be installed
choose_apps
case $? in
    0) ;;
    1) echo "Cancelled, nothing was installed."; exit 0 ;;
    *) exit 2 ;;
esac

if (( DRY_RUN )); then
    print_selection
    exit 0
fi

(( DEMO )) || preflight_checks || exit 1

TOTAL_TASKS=${#SELECTED[@]}      # the progress bar has one step per chosen app
ui_start
announce_selection

if (( DEMO )); then
    demo_setup
    ui_finish
    print_summary
    ui_game_wait
    exit 0
fi

install_selected_apps

ui_finish
print_summary
ui_game_wait
if (( ${#FAILED_STEPS[@]} > 0 )); then
    exit 1
fi
exit 0
