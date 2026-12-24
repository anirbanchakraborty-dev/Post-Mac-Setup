#!/usr/bin/env bash
#
# ╔══════════════════════════════════════════════════════════════════════╗
# ║                    MAC SETUP SCRIPT v2.0                             ║
# ║              One-shot Mac development environment setup              ║
# ║                                                                      ║
# ║  Run:  chmod +x mac-setup.sh && ./mac-setup.sh                       ║
# ║  Rerun is safe - Homebrew skips already-installed packages.          ║
# ║                                                                      ║
# ║  Flags:  --help          Show usage                                  ║
# ║          --dry-run       Show what would be installed (no changes)   ║
# ║          --upgrade       Also run 'brew upgrade' (off by default)    ║
# ║          --skip-casks    Skip GUI app (cask) installation            ║
# ║          --skip-formulae Skip CLI tool (formula) installation        ║
# ║          --skip-extras   Skip direct downloads (verible, Edge)          ║
# ║          --skip-github   Skip GitHub CLI auth + git credential setup ║
# ║          --skip-macos    Skip macOS .DS_Store defaults               ║
# ║          --skip-shell    Skip shell config (.zshrc, etc.)            ║
# ║          --skip-editor   Skip the Neovim config and Ghostty link     ║
# ║          --no-log        Don't save output to a log file             ║
# ╚══════════════════════════════════════════════════════════════════════╝
#
# NOTE: This script will ask for your password at certain points
#       (adding shells to /etc/shells, changing default shell, mactex, etc.)
#
# Re-exec under a real bash when started by some other shell. `sh mac-setup.sh`
# ignores the shebang above; on macOS /bin/sh IS bash, but in POSIX mode, where
# process substitution is disabled - so the logging line (`exec > >(tee ...)`)
# dies with "syntax error near unexpected token `>'" a third of the way in,
# AFTER the EXIT trap is armed, printing an empty summary that reads like a
# script bug rather than a wrong invocation. (`echo -e` also stops working, so
# the output picks up literal "-e " prefixes.) Arrays and [[ ]] are used
# throughout too.
#
# Testing BASH_VERSION alone is not enough: /bin/sh sets it. `set -o posix` is
# the discriminator - "on" under sh, "off" under bash 3.2 and bash 5.x alike.
# POSIXLY_CORRECT must be unset before the exec, because sh exports it and a
# fresh bash that inherits it re-enters POSIX mode, which would make this
# re-exec loop forever. The sentinel is the backstop if that ever fails anyway.
#
# Keep this block POSIX-parseable, and keep it BELOW line 21: usage() prints
# lines 3-21 of this file as the help text.
if [ -z "${BASH_VERSION:-}" ] || [ "$(set -o 2>/dev/null | awk '$1 == "posix" { print $2 }')" = "on" ]; then
    if [ -n "${MAC_SETUP_REEXEC:-}" ]; then
        echo "mac-setup.sh: could not get a non-POSIX bash. Run it as: bash $0" >&2
        exit 1
    fi
    MAC_SETUP_REEXEC=1
    export MAC_SETUP_REEXEC
    unset POSIXLY_CORRECT
    exec bash "$0" "$@"
fi

set -euo pipefail

# ─────────────────────────────────────────────────────────────────────
# ARGUMENT PARSING
# ─────────────────────────────────────────────────────────────────────
DRY_RUN=false
UPGRADE=false
SKIP_CASKS=false
SKIP_FORMULAE=false
SKIP_EXTRAS=false
SKIP_GITHUB=false
SKIP_MACOS=false
SKIP_SHELL=false
SKIP_EDITOR=false
NO_LOG=false

usage() {
    sed -n '3,21p' "$0" | sed 's/^# //; s/^#//'
    exit 0
}

for arg in "$@"; do
    case "$arg" in
        --help|-h)       usage ;;
        --dry-run)       DRY_RUN=true ;;
        --upgrade)       UPGRADE=true ;;
        --skip-casks)    SKIP_CASKS=true ;;
        --skip-formulae) SKIP_FORMULAE=true ;;
        --skip-extras)   SKIP_EXTRAS=true ;;
        --skip-github)   SKIP_GITHUB=true ;;
        --skip-macos)    SKIP_MACOS=true ;;
        --skip-shell)    SKIP_SHELL=true ;;
        --skip-editor)   SKIP_EDITOR=true ;;
        --no-log)        NO_LOG=true ;;
        *)
            echo "Unknown option: $arg (try --help)"
            exit 1
            ;;
    esac
done

# Guarded: `clear` exits non-zero when TERM is unset (piped output, cron, CI),
# and under `set -e` that would kill the run here - before the EXIT trap that
# prints the summary is even registered, so it would die with no explanation.
clear 2>/dev/null || true

# ─────────────────────────────────────────────────────────────────────
# COLORS & HELPERS
# ─────────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
success() { echo -e "${GREEN}[  OK]${NC} $1"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $1"; }
error()   { echo -e "${RED}[FAIL]${NC} $1"; }
section() {
    # Print section header and record timing for the previous section
    if [ -n "${SECTION_START:-}" ] && [ -n "${SECTION_NAME:-}" ]; then
        local elapsed=$(( SECONDS - SECTION_START ))
        info "⏱  ${SECTION_NAME} took ${elapsed}s"
    fi
    SECTION_NAME="$1"
    SECTION_START=$SECONDS
    echo -e "\n${CYAN}${BOLD}══════════════════════════════════════════════════════════════${NC}"
    echo -e "${CYAN}${BOLD}  $1${NC}"
    echo -e "${CYAN}${BOLD}══════════════════════════════════════════════════════════════${NC}\n"
}

# Track failures and successes for summary
FAILED_ITEMS=()
INSTALLED_COUNT=0
SKIPPED_COUNT=0
TOTAL_START=$SECONDS
SCRIPT_COMPLETED=false
SUDO_KEEPALIVE_PID=""

# Always print a stats summary on exit (success, failure, or Ctrl-C).
# Manual-steps section only prints when the script reached its natural end.
print_summary() {
    local exit_code=$?

    # Stop the sudo keep-alive child if it's still running.
    if [ -n "$SUDO_KEEPALIVE_PID" ] && kill -0 "$SUDO_KEEPALIVE_PID" 2>/dev/null; then
        kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    fi

    local elapsed=$(( SECONDS - TOTAL_START ))
    local mins=$(( elapsed / 60 ))
    local secs=$(( elapsed % 60 ))

    echo ""
    echo -e "${CYAN}${BOLD}══════════════════════════════════════════════════════════════${NC}"
    if $SCRIPT_COMPLETED; then
        echo -e "${CYAN}${BOLD}  Setup Complete!${NC}"
    else
        echo -e "${CYAN}${BOLD}  Setup Aborted (exit $exit_code) - partial summary${NC}"
    fi
    echo -e "${CYAN}${BOLD}══════════════════════════════════════════════════════════════${NC}"
    echo ""
    echo -e "  ${BOLD}Stats:${NC}"
    echo -e "    Newly installed:     ${GREEN}${INSTALLED_COUNT}${NC}"
    echo -e "    Already present:     ${CYAN}${SKIPPED_COUNT}${NC}"
    echo -e "    Failures:            ${YELLOW}${#FAILED_ITEMS[@]}${NC}"
    echo -e "    Total time:          ${CYAN}${mins}m ${secs}s${NC}"
    echo ""

    if [ ${#FAILED_ITEMS[@]} -gt 0 ]; then
        echo -e "${YELLOW}${BOLD}Items that had issues (may need manual attention):${NC}"
        for item in "${FAILED_ITEMS[@]}"; do
            echo -e "  ${YELLOW}•${NC} $item"
        done
        echo ""
    fi

    if $SCRIPT_COMPLETED; then
        echo -e "${BOLD}Manual steps remaining:${NC}"
        echo ""
        echo -e "  ${CYAN}•${NC} ${BOLD}Open Ghostty${NC} and use it from now on (or run: exec zsh)."
        echo "    Its settings, ~/.config/ghostty/config.ghostty, are a link into"
        echo "    ~/.config/nvim and set MesloLGS Nerd Font Mono, the font the"
        echo "    prompt's icons need. The prompt's own settings are ~/.p10k.zsh."
        echo ""
        echo -e "  ${CYAN}•${NC} ${BOLD}Set the Claude app's Code font${NC} to MesloLGS Nerd Font Mono"
        echo "    (Settings > Appearance > Code appearance > Code font). The Code"
        echo "    tab's Terminal panel draws with that font, and its default has"
        echo "    none of the prompt's icons. No dotfile can set it."
        echo ""
        echo -e "  ${CYAN}•${NC} ${BOLD}Verify Homebrew versions are default:${NC}"
        echo "    which git     → should show ${BREW_PREFIX:-/opt/homebrew}/bin/git"
        echo "    which python3 → should show ${BREW_PREFIX:-/opt/homebrew}/bin/python3"
        echo "    which zsh     → should show ${BREW_PREFIX:-/opt/homebrew}/bin/zsh"
        echo "    which bash    → should show ${BREW_PREFIX:-/opt/homebrew}/bin/bash"
        echo ""
        echo -e "  ${CYAN}•${NC} ${BOLD}Sign in to apps:${NC} Setapp, Tailscale, etc."
        echo ""

        if ! $NO_LOG && [ -n "${LOG_FILE:-}" ]; then
            echo -e "  ${BOLD}Log saved to:${NC} $LOG_FILE"
            echo ""
        fi

        echo -e "${GREEN}${BOLD}Happy coding! 🚀${NC}"
    fi
}
trap print_summary EXIT

# Run a command, or just describe it under --dry-run.
# Use as: run cmd arg1 arg2 ...   (no shell-eval; arguments preserved)
run() {
    if $DRY_RUN; then
        info "[DRY RUN] Would run: $*"
        return 0
    fi
    "$@"
}

# Install a list of formulae or casks in a single 'brew install' call
# (much faster than per-package), with per-package fallback on batch failure.
# Skips packages already installed and tracks INSTALLED_COUNT / SKIPPED_COUNT.
#
# Usage: batch_install formula pkg1 pkg2 ...
#        batch_install cask   pkg1 pkg2 ...
batch_install() {
    local kind="$1"; shift
    local items=("$@")
    
    # Build the base brew command to avoid empty array expansion errors in Bash 3.2
    local brew_cmd=(brew install)
    [[ "$kind" == "cask" ]] && brew_cmd+=(--cask)

    # Detection below is entirely read-only -- brew list, brew info, and file
    # existence -- so it runs under --dry-run too. That is deliberate: a dry
    # run that cannot see a missing app cannot warn about one, and this helper
    # exists to catch exactly that.

    # Snapshot what is already installed so we can skip without invoking brew.
    local installed_list
    if [[ "$kind" == "cask" ]]; then
        installed_list="$(brew list --cask 2>/dev/null || true)"
    else
        installed_list="$(brew list --formula 2>/dev/null || true)"
    fi

    local to_install=() claimed=()
    for item in "${items[@]}"; do
        # Strip any tap prefix (e.g. jithin-sabu/tap/purge -> purge)
        local short="${item##*/}"
        if grep -qFx -- "$short" <<<"$installed_list"; then
            claimed+=("$item")
        else
            to_install+=("$item")
        fi
    done

    # Resolve alias and versioned names before believing anything is missing.
    # `brew list --formula` prints the RESOLVED name (python@3.14) while the
    # FORMULAE array declares the stable alias (python@3), so the exact-match
    # above never found it and every run - including every dry run - reported
    # "Would install formula: python@3" for a package that was already there.
    # Pinning the array to python@3.14 would trade this for a version that
    # breaks at 3.15, so the fix belongs here rather than in the array.
    #
    # One `brew info --json=v2` over just the apparent misses settles it. The
    # `.installed` field is authoritative - non-empty whenever the package is
    # present under ANY of its names - so no name-matching heuristic is needed;
    # the alias list is used only to map the answer back to the declared token.
    # Needs jq, which the formulae step installs, so on a bare first run this
    # is skipped and the miss is real anyway.
    if (( ${#to_install[@]} > 0 )) && command -v jq >/dev/null 2>&1; then
        local alias_flag="--formula" alias_json present_names
        [[ "$kind" == "cask" ]] && alias_flag="--cask"
        if alias_json="$(brew info --json=v2 "$alias_flag" "${to_install[@]}" 2>/dev/null)" \
           && [ -n "$alias_json" ]; then
            present_names="$(printf '%s' "$alias_json" | jq -r '
                ((.formulae // [])[] | select((.installed // [] | length) > 0)
                    | [.name, .full_name] + (.aliases // []) + (.oldnames // []) | .[]),
                ((.casks // [])[] | select(.installed != null)
                    | [.token] + (.old_tokens // []) | .[])
            ' 2>/dev/null || true)"
            if [ -n "$present_names" ]; then
                local still_missing=()
                for item in "${to_install[@]}"; do
                    if grep -qFx -- "${item##*/}" <<<"$present_names"; then
                        claimed+=("$item")
                    else
                        still_missing+=("$item")
                    fi
                done
                to_install=(${still_missing[@]+"${still_missing[@]}"})
            fi
        fi
    fi

    # `brew list --cask` reports Homebrew's RECORDS, not what is on disk. Drag
    # an app to the Trash instead of running `brew uninstall --cask` and the
    # Caskroom entry survives (0 B, but present), so brew keeps listing it and
    # this script kept reporting "already installed" for an app that was gone.
    # That happened to the Claude desktop app on 2026-08-22.
    #
    # So for casks that actually ship an .app, confirm the bundle exists before
    # believing the record. One `brew info --json=v2` covers the whole list.
    # Casks with no app artifact -- the Nerd Fonts, pkg-based installs like
    # nx-studio -- have nothing to check here and are left alone.
    #
    # An app artifact can rename the bundle as it installs: claude-duet's is
    # ["Aibo.app", {"target": "Claude Duet.app"}], and only the target lands in
    # /Applications. Each object is therefore reduced to its target. Joining
    # the raw entries made jq stop at the object, so every cask after
    # claude-duet went unchecked, measured 2026-12-21.
    local to_reinstall=()
    if [[ "$kind" == "cask" && ${#claimed[@]} -gt 0 ]] && command -v jq >/dev/null 2>&1; then
        local cask_json app_line token apps found app
        if cask_json="$(brew info --json=v2 --cask "${claimed[@]}" 2>/dev/null)" && [ -n "$cask_json" ]; then
            while IFS=$'\t' read -r token apps; do
                [ -n "$token" ] || continue
                [ -n "$apps" ] || continue          # no .app artifact: nothing to verify
                found=0
                # Bash 3.2: no mapfile, so split the newline-joined list by IFS.
                local OLD_IFS="$IFS"; IFS='|'
                for app in $apps; do
                    IFS="$OLD_IFS"
                    if [ -e "/Applications/$app" ] || [ -e "$HOME/Applications/$app" ]; then
                        found=1; break
                    fi
                    IFS='|'
                done
                IFS="$OLD_IFS"
                if [ "$found" -eq 0 ]; then
                    warn "$token: Homebrew lists it, but its app is not on disk - reinstalling"
                    to_reinstall+=("$token")
                fi
            done < <(printf '%s' "$cask_json" | jq -r '
                .casks[] | [.token, ([.artifacts[]? | objects | .app? // empty | .[]?
                    | if type == "object" then .target // empty else . end] | join("|"))] | @tsv' 2>/dev/null)
        fi
    fi

    # Report the ones that survived verification, then repair the rest. A
    # plain `brew install --cask` refuses a cask brew still believes in
    # ("already installed"), so repairing needs `reinstall`.
    for item in ${claimed[@]+"${claimed[@]}"}; do
        local short="${item##*/}"
        case " ${to_reinstall[*]-} " in
            *" $short "*) ;;
            *) success "$item (already installed)"; (( SKIPPED_COUNT++ )) || true ;;
        esac
    done

    if $DRY_RUN; then
        for item in ${to_install[@]+"${to_install[@]}"}; do
            info "[DRY RUN] Would install $kind: $item"
        done
        for item in ${to_reinstall[@]+"${to_reinstall[@]}"}; do
            info "[DRY RUN] Would reinstall $kind (app missing from disk): $item"
        done
        return
    fi

    if (( ${#to_reinstall[@]} > 0 )); then
        info "Reinstalling ${#to_reinstall[@]} $kind(s) whose app is missing: ${to_reinstall[*]}"
        for item in "${to_reinstall[@]}"; do
            if brew reinstall --cask "$item" >/dev/null 2>&1; then
                success "$item (reinstalled)"
                (( INSTALLED_COUNT++ )) || true
            else
                error "Failed to reinstall $item"
                FAILED_ITEMS+=("$item (cask, reinstall)")
            fi
        done
    fi

    if (( ${#to_install[@]} == 0 )); then
        info "Nothing new to install for $kind"
        return
    fi

    # Drop packages Homebrew has DISABLED upstream before we build the batch.
    # `brew install a b c ...` refuses the entire batch when any one argument
    # is a disabled formula, so a single upstream deprecation turns one fast
    # batched call into 40+ sequential installs. (`tldr` was disabled on
    # 2025-10-24 and did exactly that.) One `brew info --json=v2` call covers
    # the whole list in about 0.3s and carries each package's disabled flag,
    # so the casualty gets named in the summary instead of being buried in
    # brew's output. Requires jq, which the formulae step installs - on a
    # first run against a bare machine jq is not there yet, so this is a
    # best-effort guard and the per-package fallback below remains the net.
    if command -v jq >/dev/null 2>&1; then
        local kind_flag="--formula"
        [[ "$kind" == "cask" ]] && kind_flag="--cask"
        local meta_json disabled_list
        if meta_json="$(brew info --json=v2 "$kind_flag" "${to_install[@]}" 2>/dev/null)" \
           && [ -n "$meta_json" ]; then
            disabled_list="$(printf '%s' "$meta_json" | jq -r '
                ((.formulae // [])[] | select(.disabled == true)
                    | [.name, .full_name] + (.aliases // []) + (.oldnames // []) | .[]),
                ((.casks // [])[] | select(.disabled == true)
                    | [.token] + (.old_tokens // []) | .[])
            ' 2>/dev/null || true)"
            if [ -n "$disabled_list" ]; then
                local kept=()
                for item in "${to_install[@]}"; do
                    local short="${item##*/}"
                    if grep -qFx -- "$short" <<<"$disabled_list" \
                       || grep -qFx -- "$item" <<<"$disabled_list"; then
                        warn "Skipping $item - Homebrew disabled this $kind upstream"
                        FAILED_ITEMS+=("$item ($kind, disabled upstream)")
                    else
                        kept+=("$item")
                    fi
                done
                # Bash 3.2 (the system bash a fresh Mac still runs this under)
                # errors on "${empty[@]}" with set -u; the ${x[@]+...} guard
                # expands to nothing instead.
                to_install=(${kept[@]+"${kept[@]}"})
            fi
        fi
        if (( ${#to_install[@]} == 0 )); then
            info "Nothing installable left for $kind"
            return
        fi
    fi

    info "Installing ${#to_install[@]} new $kind(s) in one batch: ${to_install[*]}"
    if "${brew_cmd[@]}" "${to_install[@]}"; then
        for item in "${to_install[@]}"; do
            success "$item"
            (( INSTALLED_COUNT++ )) || true
        done
        return
    fi

    warn "Batch install failed - falling back to one-by-one"
    for item in "${to_install[@]}"; do
        if "${brew_cmd[@]}" "$item"; then
            success "$item"
            (( INSTALLED_COUNT++ )) || true
        else
            warn "Failed to install $kind: $item (continuing...)"
            FAILED_ITEMS+=("$item ($kind)")
        fi
    done
}

# True when version $1 is at least version $2. `sort -V` compares each run
# of digits as a number, so 153.0.4234.100 beats 153.0.4234.32 and 10.0
# beats 9.0 - the two cases a string compare gets backwards. $1 must start
# with a digit: the "unknown" written when an Info.plist cannot be read
# sorts above every real version under -V, and must never count as current.
version_ge() {
    case "$1" in [0-9]*) ;; *) return 1 ;; esac
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]
}

# Download a .pkg from a URL and run /usr/sbin/installer on it.
# Used for vendor apps that don't have a Homebrew cask, or where the user
# explicitly wants the publisher's own installer (e.g. Microsoft Edge).
#
# Usage: install_pkg_from_url "<app-path>" "<label>" "<url>" [installed_ver] [latest_ver]
#
# A version string may carry a tag after its first space, as Edge's
# "<version> (<arch>)" does. If both installed_ver and latest_ver are
# non-empty, the tags match, and the installed version is at least the
# latest one, the install is skipped. Anything else - an older version, a
# different tag, an unreadable version - (re)downloads the .pkg over the
# top. If either is empty (e.g. couldn't fetch latest), falls back to the
# legacy behavior: skip if app_path exists, else install.
install_pkg_from_url() {
    local app_path="$1"
    local label="$2"
    local url="$3"
    local installed_ver="${4:-}"
    local latest_ver="${5:-}"

    if [ -d "$app_path" ]; then
        if [ -n "$installed_ver" ] && [ -n "$latest_ver" ]; then
            # The tag must match exactly, which is what still reinstalls an
            # x86_64 Edge over itself at the current version. The version only
            # has to be at least the latest: an app that updates itself can
            # run ahead of the feed that names "latest", and treating that as
            # stale would downgrade it on every run.
            local installed_num="${installed_ver%% *}"
            local latest_num="${latest_ver%% *}"
            if [ "${installed_ver#"$installed_num"}" = "${latest_ver#"$latest_num"}" ] \
                && version_ge "$installed_num" "$latest_num"; then
                if [ "$installed_num" = "$latest_num" ]; then
                    success "$label (already installed, $installed_ver up to date)"
                else
                    success "$label (already installed, $installed_ver is newer than the $latest_ver on offer)"
                fi
                (( SKIPPED_COUNT++ )) || true
                return
            else
                info "$label installed: $installed_ver, latest: $latest_ver - upgrading"
                # fall through to download + install
            fi
        else
            success "$label (already installed)"
            (( SKIPPED_COUNT++ )) || true
            return
        fi
    fi

    if $DRY_RUN; then
        info "[DRY RUN] Would download $label from $url and run 'sudo installer -pkg ... -target /'"
        return
    fi

    local tmpdir pkg_path
    tmpdir="$(mktemp -d)"
    # Filename matters for installer logging only; .pkg extension required.
    pkg_path="$tmpdir/$(echo "$label" | tr ' ' '_').pkg"

    info "Downloading $label from $url ..."
    if ! curl -fsSL --retry 3 --retry-delay 2 -o "$pkg_path" "$url"; then
        warn "Failed to download $label"
        FAILED_ITEMS+=("$label (download)")
        rm -rf "$tmpdir"
        return
    fi

    info "Installing $label (requires sudo)..."
    if sudo installer -pkg "$pkg_path" -target /; then
        success "$label"
        (( INSTALLED_COUNT++ )) || true
    else
        warn "Failed to install $label via /usr/sbin/installer"
        FAILED_ITEMS+=("$label (installer)")
    fi
    rm -rf "$tmpdir"
}

# Install prebuilt binaries from a project's own release tarball into
# ~/.local/bin. This is for tools with no working Homebrew source at all -
# not merely no cask, but no formula that still loads.
#
# Usage: install_binaries_from_tarball "<label>" "<url>" "<probe>" [installed_ver] [latest_ver]
#
# Skips and upgrades like install_pkg_from_url, except that the versions are
# compared as plain strings: equal versions skip, differing versions
# reinstall over the top, and an empty version on either side degrades to
# "install only if <probe> is missing".
install_binaries_from_tarball() {
    local label="$1"
    local url="$2"
    local probe="$3"
    local installed_ver="${4:-}"
    local latest_ver="${5:-}"
    local dest="$HOME/.local/bin"

    if [ -x "$dest/$probe" ]; then
        if [ -n "$installed_ver" ] && [ -n "$latest_ver" ]; then
            if [ "$installed_ver" = "$latest_ver" ]; then
                success "$label (already installed, $installed_ver up to date)"
                (( SKIPPED_COUNT++ )) || true
                return
            fi
            info "$label installed: $installed_ver, latest: $latest_ver - upgrading"
        else
            success "$label (already installed)"
            (( SKIPPED_COUNT++ )) || true
            return
        fi
    fi

    if $DRY_RUN; then
        info "[DRY RUN] Would download $label from $url and install its binaries into $dest"
        return
    fi

    local tmpdir bindir f n=0
    tmpdir="$(mktemp -d)"
    if ! curl -fsSL -o "$tmpdir/release.tar.gz" "$url"; then
        warn "Failed to download $label from $url"
        FAILED_ITEMS+=("$label (download)")
        rm -rf "$tmpdir"; return
    fi
    if ! tar xzf "$tmpdir/release.tar.gz" -C "$tmpdir" 2>/dev/null; then
        warn "Failed to unpack the $label tarball"
        FAILED_ITEMS+=("$label (unpack)")
        rm -rf "$tmpdir"; return
    fi

    # Release tarballs normally unpack to a single versioned directory with a
    # bin/ inside. Find that bin/ rather than assuming its name: the name
    # carries the version, so it changes with every release.
    bindir="$(find "$tmpdir" -type d -name bin -print -quit 2>/dev/null || true)"
    [ -n "$bindir" ] || bindir="$tmpdir"

    mkdir -p "$dest"
    for f in "$bindir"/*; do
        [ -f "$f" ] && [ -x "$f" ] || continue
        install -m 0755 "$f" "$dest/" && n=$((n+1))
    done
    rm -rf "$tmpdir"

    if [ "$n" -eq 0 ] || [ ! -x "$dest/$probe" ]; then
        warn "Unpacked $label but found no executable named $probe to install"
        FAILED_ITEMS+=("$label (tarball held nothing usable)")
        return
    fi

    success "$label ($n binaries into $dest)"
    (( INSTALLED_COUNT++ )) || true

    # This function exists because a packaged build was unusable, so do not
    # then trust that the tarball holds what its filename implies. Verible
    # ships one asset named "macOS" with no architecture in the name at all,
    # which is exactly the shape of the Edge fwlink trap below.
    if [ "$HOST_ARCH" = "arm64" ] && ! lipo -archs "$dest/$probe" 2>/dev/null | grep -q 'arm64'; then
        warn "$label on disk is not a native arm64 build - it will run under Rosetta"
        FAILED_ITEMS+=("$label (installed build is not native arm64)")
    fi
}

# ─────────────────────────────────────────────────────────────────────
# LOGGING - tee all output to a timestamped log file
# Uses ~/Library/Logs (the macOS-native log location) so logs survive
# reboots and the periodic /tmp purge.
# ─────────────────────────────────────────────────────────────────────
LOG_DIR="$HOME/Library/Logs/mac-setup"
LOG_FILE="$LOG_DIR/mac-setup-$(date +%Y%m%d_%H%M%S).log"

if ! $NO_LOG; then
    mkdir -p "$LOG_DIR"
    # Redirect stdout and stderr through tee so everything is logged
    exec > >(tee -a "$LOG_FILE") 2>&1
    info "Logging to $LOG_FILE"
fi

# ─────────────────────────────────────────────────────────────────────
# PREFLIGHT CHECKS
# ─────────────────────────────────────────────────────────────────────
section "Preflight Checks"

# Network connectivity check
info "Checking internet connectivity..."
if ! curl -s --head --max-time 5 https://github.com >/dev/null 2>&1; then
    error "No internet connection. This script requires network access."
    exit 1
fi
success "Internet connection OK"

# Show what will be done based on flags
if $DRY_RUN; then
    warn "DRY RUN MODE - no changes will be made"
fi
echo ""
echo -e "  ${BOLD}Configuration:${NC}"
echo -e "    Formulae (CLI):    $( $SKIP_FORMULAE && echo "${YELLOW}SKIP${NC}" || echo "${GREEN}install${NC}" )"
echo -e "    Casks (GUI):       $( $SKIP_CASKS    && echo "${YELLOW}SKIP${NC}" || echo "${GREEN}install${NC}" )"
echo -e "    Extras (direct):   $( $SKIP_EXTRAS   && echo "${YELLOW}SKIP${NC}" || echo "${GREEN}install${NC}" )"
echo -e "    GitHub CLI auth:   $( $SKIP_GITHUB  && echo "${YELLOW}SKIP${NC}" || echo "${GREEN}configure${NC}" )"
echo -e "    macOS defaults:    $( $SKIP_MACOS    && echo "${YELLOW}SKIP${NC}" || echo "${GREEN}apply${NC}" )"
echo -e "    Shell config:      $( $SKIP_SHELL    && echo "${YELLOW}SKIP${NC}" || echo "${GREEN}configure${NC}" )"
echo -e "    Editor config:     $( $SKIP_EDITOR   && echo "${YELLOW}SKIP${NC}" || echo "${GREEN}configure${NC}" )"
echo ""

if ! $DRY_RUN; then
    read -r -p "  Press Enter to continue (or Ctrl-C to abort)... "
fi

# Cache sudo credentials upfront so /etc/shells, chsh, etc. don't block
# halfway through a 5 GB MacTeX download. Background keep-alive refreshes
# the timestamp every minute until the script exits.
if ! $DRY_RUN; then
    info "Caching sudo credentials (you'll be prompted once)..."
    if ! sudo -v; then
        error "Could not obtain sudo. Some steps (e.g. /etc/shells, chsh) will fail."
    else
        # Keep the sudo timestamp warm; child exits when this script does.
        ( while kill -0 "$$" 2>/dev/null; do sudo -n true 2>/dev/null; sleep 60; done ) &
        SUDO_KEEPALIVE_PID=$!
        info "Sudo cached (keep-alive PID: $SUDO_KEEPALIVE_PID)"
    fi
fi

# Ensure Xcode CLT is installed (required by Homebrew and many formulae).
# 'xcode-select --install' returns immediately and pops a GUI installer;
# poll until the toolchain is actually present rather than waiting for a key.
if ! xcode-select -p &>/dev/null; then
    if $DRY_RUN; then
        info "[DRY RUN] Would install Xcode Command Line Tools"
    else
        info "Installing Xcode Command Line Tools (GUI installer will appear)..."
        xcode-select --install 2>/dev/null || true
        info "Waiting for installation to complete (polling every 5s)..."
        until xcode-select -p &>/dev/null; do
            sleep 5
        done
    fi
fi
success "Xcode CLT installed"

# Install Homebrew if not present
if ! command -v brew &>/dev/null; then
    if $DRY_RUN; then
        info "[DRY RUN] Would install Homebrew"
        warn "Cannot continue dry run without Homebrew. Exiting."
        exit 0
    fi
    info "Homebrew not found. Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

    # Post-install: add Homebrew to PATH for this session and shell profile
    # Apple Silicon uses /opt/homebrew, Intel uses /usr/local
    if [[ -f /opt/homebrew/bin/brew ]]; then
        BREW_PATH="/opt/homebrew/bin/brew"
    elif [[ -f /usr/local/bin/brew ]]; then
        BREW_PATH="/usr/local/bin/brew"
    else
        error "Homebrew installed but binary not found in expected locations."
        exit 1
    fi

    # Activate Homebrew in the current session
    eval "$("$BREW_PATH" shellenv)"

    # New shells get Homebrew from the HOMEBREW-ENV block that the shell config
    # step writes into ~/.zsh_paths, which ~/.zshenv and ~/.zprofile load, so
    # nothing is written to ~/.zprofile here and brew shellenv runs once per
    # shell. With --skip-shell that block is not written: add
    # eval "$(/opt/homebrew/bin/brew shellenv)" to your own ~/.zprofile then.

    success "Homebrew installed and configured"
else
    success "Homebrew found: $(brew --version | head -1)"
fi

# Determine Homebrew prefix (Apple Silicon vs Intel)
BREW_PREFIX="$(brew --prefix)"
info "Homebrew prefix: $BREW_PREFIX"

# ─────────────────────────────────────────────────────────────────────
# UPDATE HOMEBREW
# ─────────────────────────────────────────────────────────────────────
section "Updating Homebrew"
run brew update
if $UPGRADE; then
    info "--upgrade flag set: upgrading already-installed packages..."
    run brew upgrade
else
    info "Skipping 'brew upgrade' (pass --upgrade to enable)"
fi
success "Homebrew updated"

# ─────────────────────────────────────────────────────────────────────
# TAPS (third-party repositories)
# ─────────────────────────────────────────────────────────────────────
section "Adding Taps"

# Write each entry the way `brew tap` PRINTS it - "<user>/<name>", with no
# "homebrew-" prefix - because the already-tapped check below is a full-line
# grep against that output. "Valkyrie00/homebrew-bbrew" could never match the
# printed "valkyrie00/bbrew", so that tap was re-tapped on every single run and
# counted as newly installed in the summary. (The -i flag covers the casing;
# the "homebrew-" prefix is what actually broke it.)
TAPS=(
    # Empty since 2026-09-15. jithin-sabu/tap was the last one and it existed for
    # a single cask, purge, which was uninstalled. A tap with nothing installed
    # from it is not inert - Homebrew evaluates every formula in every tap when
    # it enumerates packages - so it was untapped rather than left declared.
)

# Empty is a legitimate state for this array and for TRUST_FORMULAE below, and
# it has to be spelled carefully. On a Mac that has not installed Homebrew yet,
# `/usr/bin/env bash` resolves to the system bash 3.2, where `"${ARR[@]}"` on an
# EMPTY array counts as an unbound variable under `set -u` and aborts the run -
# the very run whose job is to install the newer bash. Bash 4.4 fixed that, so
# the bug would be invisible on this machine and fatal on a clean one. Every
# expansion of these two arrays therefore uses the `${ARR[@]+"${ARR[@]}"}` form,
# which yields nothing at all when the array is empty and is quoted correctly
# when it is not. Do not "simplify" it back.

# Each tap above is TRUSTED right after it is tapped. Recent Homebrew sets
# $HOMEBREW_REQUIRE_TAP_TRUST by default and refuses to load formulae from
# untrusted third-party taps - it prints "Skipping <tap> because it is not
# trusted" and silently leaves the package uninstalled, so a tapped package
# installed without this is a no-op and `brew upgrade` skips it too. Three taps
# have been dropped from this list rather than repaired: bbrew's, once it
# graduated to homebrew/core (2026-08-21); chipsalliance/verible's, once its
# formula stopped loading at all (2026-09-06 - see EXTRAS, where verible now
# comes from); and jithin-sabu/tap's, once purge was uninstalled (2026-09-15).
# Trust is recorded in ~/.homebrew/trust.json
# (or $XDG_CONFIG_HOME/homebrew/trust.json when that env var is set).
#
# Trust is granted at TAP level rather than per-formula. Per-formula trust is
# tighter, but $HOMEBREW_REQUIRE_TAP_TRUST also gates the commands that
# evaluate every formula and cask - which is what `brew bundle dump` in the
# cleanup step does - so a tap-level entry is what keeps the whole run clean.
#
# The formulae below are then resolved as a check that the trust actually
# took: `brew info` resolves against the tap, so a typo in a tap name or a
# tap that failed to clone surfaces here as a reported failure instead of a
# silent no-op at install time.
# Despite the name, this array holds tapped CASKS as well as formulae - the
# resolution check below tries both. Keeping one list means a new tap cannot be
# added without also proving it resolves.
TRUST_FORMULAE=(
    # Empty, and it stays in step with TAPS above: a new tap needs an entry in
    # both, and removing a tap means removing both.
)

if $DRY_RUN; then
    for tap in ${TAPS[@]+"${TAPS[@]}"}; do
        info "[DRY RUN] Would tap and trust: $tap"
    done
    for f in ${TRUST_FORMULAE[@]+"${TRUST_FORMULAE[@]}"}; do
        info "[DRY RUN] Would verify tapped formula resolves: $f"
    done
else
    EXISTING_TAPS="$(brew tap)"
    for tap in ${TAPS[@]+"${TAPS[@]}"}; do
        if grep -qFix -- "$tap" <<<"$EXISTING_TAPS"; then
            success "tap: $tap (already tapped)"
            (( SKIPPED_COUNT++ )) || true
        else
            info "Tapping $tap..."
            if brew tap "$tap"; then
                success "tap: $tap"
                (( INSTALLED_COUNT++ )) || true
            else
                warn "Failed to tap: $tap"
                FAILED_ITEMS+=("tap: $tap")
            fi
        fi

        # Trust the tap so the install/upgrade steps below actually load its
        # formulae. `brew trust` is a recent subcommand; older Homebrew lacks
        # it and also does not enforce trust, so guard on its availability.
        # Re-trusting an already-trusted tap prints "Already trusted tap" and
        # changes nothing, so this is safe on every rerun.
        if brew trust --help >/dev/null 2>&1; then
            brew trust --tap "$tap" >/dev/null 2>&1 || true
        fi
    done

    # Verify each tapped package now resolves. `brew trust` does no existence
    # check of its own, so its exit code cannot confirm the tap is usable;
    # `brew info` does resolve against the tap, which turns a typo or a tap
    # that failed to clone into a reported failure rather than a package that
    # quietly never installs.
    #
    # Both --formula and --cask are tried, because this list may hold either
    # kind. The check was --formula only until 2026-08-27, which was fine while
    # every entry was a formula; adding the tapped cask jithin-sabu/tap/purge
    # made it report a working tap as broken. That cask is gone now and the list
    # is empty, so keep both flags - the next tapped cask must not reintroduce
    # the same false failure. Neither can be dropped in favour of a bare
    # `brew info`, which is ambiguous when a formula and a cask share a name.
    if brew trust --help >/dev/null 2>&1; then
        for f in ${TRUST_FORMULAE[@]+"${TRUST_FORMULAE[@]}"}; do
            if brew info --formula "$f" >/dev/null 2>&1 || brew info --cask "$f" >/dev/null 2>&1; then
                success "trusted and resolvable: $f"
            else
                warn "Could not resolve $f (typo in TRUST_FORMULAE or missing tap?) - brew may skip it"
                FAILED_ITEMS+=("trust: $f")
            fi
        done
    else
        info "brew trust unavailable on this Homebrew - tap-trust step skipped"
    fi
fi

# Report third-party taps this script does not manage.
#
# Added 2026-09-06, after two unmanaged taps were found on the reference Mac.
# One of them, chipsalliance/verible, had gone dead upstream and was breaking
# every `brew install` on the machine with `Error: Failed to import`; the
# other, emrul/portal, was tapped for a cask that was never installed and only
# printed a `postflight is deprecated` warning on each run. Neither was
# visible to this script, because it only ever looked at taps it added itself.
#
# A tapped repository is not inert. Homebrew loads its formulae whenever it
# enumerates packages, so an abandoned tap becomes a fault in every later brew
# command, however unrelated. That makes an undeclared tap worth reporting.
#
# This only reports. Tapping something by hand is a legitimate thing to do and
# the script has no business untapping it - but it should say so, because the
# alternative is finding out through an error message about a formula you did
# not know you had.
#
# This check reads and never writes, so it runs under --dry-run too: a dry run
# is the cheapest place to be told about a tap that is about to break things.
UNMANAGED_TAPS=()
while IFS= read -r t; do
    [ -n "$t" ] || continue
    case "$t" in homebrew/*) continue ;; esac
    for known in ${TAPS[@]+"${TAPS[@]}"}; do
        [ "$t" = "$known" ] && continue 2
    done
    UNMANAGED_TAPS+=("$t")
done < <(brew tap 2>/dev/null || true)

if [ "${#UNMANAGED_TAPS[@]}" -gt 0 ]; then
    for t in "${UNMANAGED_TAPS[@]}"; do
        warn "tap not managed by this script: $t (brew untap $t if you no longer need it)"
    done
else
    success "no unmanaged third-party taps"
fi

# ─────────────────────────────────────────────────────────────────────
# FORMULAE (CLI tools - brew install)
# ─────────────────────────────────────────────────────────────────────
section "Installing Formulae (CLI Tools)"

FORMULAE=(
    # Shells
    bash                # Updated bash (replaces macOS system bash 3.x)
    zsh                 # Updated zsh (replaces macOS system zsh)

    # Version control
    git                 # Updated git (replaces macOS system git)
    git-lfs             # Git Large File Storage
    gh                  # GitHub CLI (pr, issue, repo, etc.)
    git-filter-repo     # Rewrite git history (purge files, rewrite authors)

    # Languages & runtimes
    python@3            # Latest Python 3 (replaces macOS system python)
    node                # Node.js (includes npm)
    pnpm                # Fast Node.js package manager
    r                   # R language for statistical computing
    octave              # GNU Octave, a MATLAB-compatible language for numerical computing
    gcc                 # GNU Compiler Collection (C, C++, Fortran)
    go                  # Go programming language
    rustup              # Rust toolchain installer (includes cargo, rustc)
    cargo-deny          # Checks a Rust project's licences and security advisories

    # Python tooling
    uv                  # Fast Python package manager

    # EDA / Hardware design
    icarus-verilog      # Verilog simulation and synthesis
    yosys               # Verilog RTL synthesis
    sby                 # SymbiYosys - formal verification front-end for Yosys
    verilator           # Verilog/SystemVerilog simulator
    sv2v                # SystemVerilog to Verilog converter, so Yosys can read whole SystemVerilog cores
    surfer              # Waveform viewer (VCD, FST, GHW)
    nvc                 # VHDL compiler and simulator
    icestorm            # Lattice iCE40 bitstream tools (icepack, icetime)
    nextpnr-ice40       # Place and route for iCE40, with a timing report
    yices2              # SMT solver for SymbiYosys
    bitwuzla            # SMT solver for SymbiYosys, for bit-vector problems
    gawk                # GNU awk, which MCY's example scripts call by name (see Extras)
    graphviz            # Graph visualization (dot, neato, etc.)

    # Build prerequisites for compiling OpenSTA and OpenROAD from source. Bison
    # and flex are keg-only because macOS ships its own copies (bison 2.3 and
    # flex 2.6.4), and tcl-tk@8 is keg-only because it is a versioned formula,
    # so none of the three is on PATH. A build reaches the Homebrew copy through
    # its own flags or PATH, the way llvm is reached, rather than by shadowing
    # the system tool for every other build.
    bazelisk            # Bazel launcher, picks the Bazel version a project pins
    bison               # Parser generator (keg-only)
    flex                # Lexer generator (keg-only)
    swig                # Generates scripting-language bindings for C and C++ code
    tcl-tk@8            # Tcl/Tk 8.6 (keg-only)
    make                # GNU Make 4.x, installed as gmake because macOS ships make 3.81

    # RISC-V toolchain (for the CPU-design-from-scratch project)
    riscv64-elf-gcc     # Bare-metal RISC-V cross compiler (riscv64-elf target)
    dtc                 # Device tree compiler
    boost               # C++ libraries that Spike, the RISC-V reference simulator, builds against

    # Media & audio (Manim narration pipeline)
    ffmpeg              # Audio/video transcode and mux
    espeak-ng           # Speech synthesiser, used for narration scratch tracks

    # Music notation and playback
    lilypond            # Music engraving: typesets scores from plain-text source
    fluid-synth         # SoundFont synthesiser that plays MIDI back as audio

    # Terminal utilities
    tree                # Directory listing as tree
    fzf                 # Fuzzy finder
    jq                  # JSON processor
    eza                 # Modern replacement for ls (colors, icons)
    zoxide              # Smarter cd command ("oxide")
    ripgrep             # Fast grep replacement (rg)
    coreutils           # GNU core utilities (gls, gdate, etc.)
    wget                # Network downloader
    curl                # URL transfer tool (updated)
    bat                 # Cat clone with syntax highlighting
    fd                  # Fast find replacement
    htop                # Interactive process viewer
    tlrc                # Simplified man pages (the `tldr` formula was disabled upstream 2025-10-24)
    dust                # Intuitive disk usage (du replacement)
    bottom              # System monitor (btm command)
    hyperfine           # Command-line benchmarking tool
    difftastic          # Structural diff tool (understands syntax)

    # Build tools
    cmake               # Cross-platform build system
    llvm                # LLVM compiler infrastructure
    pandoc              # Universal document converter
    plantuml            # UML/sequence/activity diagrams from plain text (uses graphviz)
    poppler             # PDF utilities (pdftotext, pdfinfo, pdftoppm, pdfimages)
    pkgconf             # Compiler and linker flags for C libraries (pkg-config)

    # Editor tooling (language servers and formatters, for any editor that starts them)
    basedpyright        # Python language server (a Pyright fork)
    ruff                # Python linter and formatter
    typescript-language-server # TypeScript and JavaScript language server
    bash-language-server # Bash language server
    vscode-langservers-extracted # JSON, CSS and HTML language servers from VS Code
    yaml-language-server # YAML language server
    asm-lsp             # Assembly language server (GNU and NASM, x86-64 and ARM64).
                        # Needs a .asm-lsp.toml per project naming the assembler and
                        # instruction set: it defaults to GNU syntax and the HOST
                        # architecture, so on an Apple-silicon Mac a GNU x86-64 file
                        # gets no hover at all, and a NASM x86-64 file gets ARM64
                        # documentation for the same mnemonic, with no error.
    dockerfile-language-server # Dockerfile language server
    lua-language-server # Lua language server
    ruby-lsp            # Ruby language server (Shopify's)
    jdtls               # Java language server (Eclipse JDT)
    elixir-ls           # Elixir language server
    taplo               # TOML language server and formatter
    shellcheck          # Shell script linter; bash-language-server calls it
    prettier            # Formatter for JavaScript, TypeScript, CSS, JSON and YAML
    shfmt               # Shell script formatter
    direnv              # Per-project environment variables, read from a folder's .envrc
    delve               # Go debugger (dlv)
    dotnet              # The .NET SDK, which carries the `dotnet tool' installer below
    #
    # Deliberately NOT listed: elixir and ruby. Each is a runtime dependency of
    # the language server above it - `brew uses --installed elixir` is exactly
    # elixir-ls, and ruby's is ruby-lsp - so a bare machine gets both without
    # asking, and Homebrew does not mark a dependency installed_on_request.
    # Declaring them here would put two names in this array that a Brewfile
    # dump never prints, which is the drift the header of that file exists to
    # explain. Same call as gcc above.

    # Neovim and the programs its configuration calls (github.com/anirbanchakraborty-dev/ACH-NEOVIM)
    neovim              # Neovim, the editor
    stylua              # Lua formatter, for Neovim's own configuration
    tree-sitter-cli     # Builds the tree-sitter parsers Neovim highlights with
    lazygit             # Git in a terminal window, opened from Neovim
    newsboat            # RSS and Atom feed reader, opened from Neovim
    imagemagick         # Converts images so Neovim can draw them in Ghostty

    # Homebrew TUI
    bbrew               # Bold Brew - TUI for Homebrew (now in homebrew/core)

    # Deliberately NOT listed: ghostscript. It is a declared dependency of the
    # mactex cask below, so a bare machine gets it automatically. Homebrew 6.x
    # marks cask-required formulae installed_on_request, so it surfaces in
    # `brew bundle dump` and looks like undeclared drift on every audit - it
    # is not. Same call was made in f0c9a03; see also gcc, which IS listed but
    # arrives transitively via r/openblas.
    #
    # pkgconf was left out on the same reasoning until 2026-09-13, and the
    # reasoning did not hold for it. It is a BUILD dependency of many formulae
    # above, but nothing installed needs it at run time (`brew uses --installed
    # pkgconf` is empty), and Homebrew installs bottles without their build
    # dependencies. A bare machine would therefore never get it.
)

if $SKIP_FORMULAE; then
    warn "Skipping formulae (--skip-formulae)"
else
    batch_install formula "${FORMULAE[@]}"
fi

# ─────────────────────────────────────────────────────────────────────
# ON_DEMAND (declared here, never installed by this script)
# ─────────────────────────────────────────────────────────────────────
# The compilers and runtimes that ACH-NEOVIM, the Neovim configuration this
# Mac runs (github.com/anirbanchakraborty-dev/ACH-NEOVIM), offers to install
# the first time a file needs one. Neovim asks once, naming the package and
# its rough size, and on a yes runs `brew install` in the background. This
# script installs none of them and the Brewfile leaves them out, so a new Mac
# starts without any. The list is here so a check run before each push
# accepts one that a yes put on this Mac instead of calling it undeclared, and
# a test fails when it differs from what the configuration's scripts/on-demand
# prints, so keep it sorted, one name per line. dotnet, go, lilypond, llvm, r
# and rustup are in FORMULAE as well, because tools above or the music lessons
# need them from the start; those six are installed, and kept in the Brewfile,
# for that reason.
ON_DEMAND=(
    coursier            # Scala's installer
    dart-sdk            # Dart
    dotnet              # .NET, for C# and F#
    elan-init           # Lean's installer
    elixir              # Elixir
    erlang              # Erlang
    fish                # fish shell
    ghcup               # Haskell's installer
    gleam               # Gleam
    go                  # Go
    julia               # Julia
    lilypond            # LilyPond, which engraves scores for Swara
    llvm                # LLVM: clang and clangd, for C and C++
    nixfmt              # Nix's formatter, since Mason's is built for Linux only
    nushell             # Nushell
    opam                # OCaml's package manager
    openjdk@21          # Java 21
    php                 # PHP
    powershell          # PowerShell
    r                   # R
    ruby                # Ruby, newer than the copy macOS ships
    rustup              # Rust's installer
    zig                 # Zig
)

# ─────────────────────────────────────────────────────────────────────
# CASKS (GUI apps & fonts - brew install --cask)
# ─────────────────────────────────────────────────────────────────────
section "Installing Casks (GUI Apps)"

CASKS=(
    # Editors & IDEs
    visual-studio-code  # Code editor by Microsoft
    coteditor           # Lightweight plain-text editor for macOS
    jetbrains-toolbox   # JetBrains Toolbox App (installs and updates PyCharm and the other JetBrains IDEs)

    # AI
    claude              # Anthropic Claude desktop app (GUI)
    claude-code         # Anthropic Claude Code (terminal CLI assistant)
    claude-duet         # Anthropic Claude Duet, the AI agent desktop app (installs as Claude Duet.app)
    perplexity          # Perplexity desktop app (AI answer engine)
    lm-studio           # Local LLM runner (discover, download, run models offline)

    # Productivity
    microsoft-office    # Microsoft 365 (Word, Excel, PowerPoint, etc.)
    setapp              # Setapp app subscription platform

    # LaTeX
    mactex              # Full TeX Live distribution (large ~5 GB download)
    texifier            # LaTeX editor for macOS
    skim                # PDF viewer with SyncTeX support (preferred for LaTeX)

    # Research & graphics
    zotero              # Reference manager
    inkscape            # Vector graphics editor

    # Photography (Nikon Z6III workflow)
    nx-studio           # Nikon viewing/processing/editing suite (pkg install, no .app artifact)

    # Media & audio
    focusrite-control-2 # Control panel for Focusrite audio interfaces (4th generation and newer)
    musescore           # Music notation editor that also plays scores back

    # Terminal
    ghostty             # Terminal emulator; draws images and runs Neovim

    # Networking & security
    tailscale-app       # Mesh VPN (cask renamed from 'tailscale' upstream)
    surfshark           # Commercial VPN client

    # Browser & messaging
    whatsapp            # WhatsApp desktop

    # Window management
    loop                # Window manager (replaced rectangle-pro 2026-08-27)

    # Menu bar
    blip                # Wallpaper manager

    # System maintenance
    keyboardcleantool   # Blocks keyboard and Touch Bar input while you clean the keys

    # Fonts (Nerd Font patched - Powerlevel10k's icons need them; Ghostty's settings name Meslo and VS Code's name JetBrains Mono)
    font-meslo-lg-nerd-font
    font-jetbrains-mono-nerd-font

    # Fonts (text and display faces used in design work). Only two of these are
    # referenced by a build: font-inter is the website's body face
    # (291 references under its src/, measured 2026-09-06) and font-caveat
    # appears once. The rest are display and handwriting faces that are picked
    # by hand in Inkscape and in slide decks, so nothing will fail if one is
    # missing - they are listed because a new Mac should come up with the same
    # menu the old one had, not because a build resolves them.
    font-inter
    font-poppins
    font-archivo
    font-archivo-black
    font-anton
    font-bebas-neue
    font-caveat
    font-patrick-hand
    font-architects-daughter
)

if $SKIP_CASKS; then
    warn "Skipping casks (--skip-casks)"
else
    batch_install cask "${CASKS[@]}"
fi

# ─────────────────────────────────────────────────────────────────────
# NPM GLOBAL PACKAGES (requires node to be installed first)
# ─────────────────────────────────────────────────────────────────────
section "Installing npm Global Packages"

# Ensure Homebrew node is on PATH for this session
export PATH="$BREW_PREFIX/bin:$PATH"

# Each entry is `<npm package>|<what it is for>'. The package name is what npm
# is asked for and what the already-installed check greps, so a scoped name
# like @mdx-js/language-server is written here exactly as npm spells it.
NPM_GLOBALS=(
    "netlistsvg|schematic viewer for Yosys JSON netlists"
    "@mdx-js/language-server|MDX language server, for the website's .mdx content"
    "intelephense|PHP language server"
)

# Detection runs under --dry-run too. It is read-only, and an unconditional
# "[DRY RUN] Would install" placed ahead of it reported packages that were
# already present - the same early-return bug batch_install had until
# 2026-08-22. A dry run that cannot tell present from missing reports nothing.
for entry in "${NPM_GLOBALS[@]}"; do
    npm_pkg="${entry%%|*}"
    npm_what="${entry#*|}"
    if ! command -v npm &>/dev/null; then
        warn "npm not found - skipping $npm_pkg. Install node first, then run: npm install -g $npm_pkg"
        FAILED_ITEMS+=("$npm_pkg (npm)")
    elif npm list -g --depth=0 "$npm_pkg" &>/dev/null; then
        success "$npm_pkg (npm) (already installed)"
        (( SKIPPED_COUNT++ )) || true
    elif $DRY_RUN; then
        info "[DRY RUN] Would install $npm_pkg via npm"
    else
        info "Installing $npm_pkg ($npm_what)..."
        if npm install -g "$npm_pkg"; then
            success "$npm_pkg (npm)"
            (( INSTALLED_COUNT++ )) || true
        else
            warn "Failed to install $npm_pkg"
            FAILED_ITEMS+=("$npm_pkg (npm)")
        fi
    fi
done

# ──────────────────────────────────────────────────────────────────
# uv TOOL GLOBAL PACKAGES (CLI tools installed via `uv tool install`)
# ─────────────────────────────────────────────────────────────────────
section "Installing uv Tool Global Packages"

# Detection runs under --dry-run too. It is read-only, and an unconditional
# "[DRY RUN] Would install" placed ahead of it reported packages that were
# already present - the same early-return bug batch_install had until
# 2026-08-22. A dry run that cannot tell present from missing reports nothing.
# Each entry is `<PyPI package>|<what it is for>'. debugpy is here rather than
# in a project's own virtual environment because a debugger runs the adapter
# out of this tool environment and gives the debugged program a different
# interpreter, so one install serves every project. mlx-whisper is OpenAI's
# Whisper speech recognition ported to Apple's MLX, so it transcribes on the
# GPU of an Apple Silicon Mac; the CLI is `mlx_whisper`.
# Each tool is built on a uv-managed Python (--managed-python), never on
# Homebrew's. A tool environment points at the interpreter it was built on, and
# Homebrew removes python@3.14 when python@3.15 replaces it, so on 2026-10-25
# graphifyy (removed 2026-11-12) and skillspector lost theirs and vanished
# from `uv tool list`.
# uv keeps its own Pythons until told to remove them, and debugpy, which was
# already on one, survived the same upgrade.
UV_TOOLS=(
    "debugpy|Python debug adapter, run out of its own tool environment"
    "mlx-whisper|speech recognition on Apple Silicon, run locally"
)

for entry in "${UV_TOOLS[@]}"; do
    uv_pkg="${entry%%|*}"
    uv_what="${entry#*|}"
    if ! command -v uv &>/dev/null; then
        warn "uv not found - skipping $uv_pkg. uv comes from the Homebrew formulae step above; if it failed, install manually then run: uv tool install --managed-python $uv_pkg"
        FAILED_ITEMS+=("$uv_pkg (uv tool)")
    elif uv tool list 2>/dev/null | grep -q "^$uv_pkg "; then
        success "$uv_pkg (uv tool) (already installed)"
        (( SKIPPED_COUNT++ )) || true
    elif $DRY_RUN; then
        info "[DRY RUN] Would install $uv_pkg via uv tool"
    else
        info "Installing $uv_pkg ($uv_what)..."
        if uv tool install --managed-python "$uv_pkg"; then
            success "$uv_pkg (uv tool)"
            (( INSTALLED_COUNT++ )) || true
        else
            warn "Failed to install $uv_pkg via uv tool"
            FAILED_ITEMS+=("$uv_pkg (uv tool)")
        fi
    fi
done

# ──────────────────────────────────────────────────────────────────
# .NET GLOBAL TOOLS (CLI tools installed via `dotnet tool install -g`)
# ─────────────────────────────────────────────────────────────────────
section "Installing .NET Global Tools"

# csharp-ls is a C# language server. It is a .NET tool
# rather than a Homebrew formula because none exists, and `dotnet tool' puts it
# in ~/.dotnet/tools, which the PATH block below adds.
if ! command -v dotnet &>/dev/null; then
    warn "dotnet not found - skipping csharp-ls. dotnet comes from the Homebrew formulae step above; if it failed, install manually then run: dotnet tool install -g csharp-ls"
    FAILED_ITEMS+=("csharp-ls (dotnet tool)")
elif [[ -x "$HOME/.dotnet/tools/csharp-ls" ]]; then
    success "csharp-ls (dotnet tool) (already installed)"
    (( SKIPPED_COUNT++ )) || true
elif $DRY_RUN; then
    info "[DRY RUN] Would install csharp-ls via dotnet tool"
else
    info "Installing csharp-ls (C# language server)..."
    if dotnet tool install -g csharp-ls; then
        success "csharp-ls (dotnet tool)"
        (( INSTALLED_COUNT++ )) || true
    else
        warn "Failed to install csharp-ls via dotnet tool"
        FAILED_ITEMS+=("csharp-ls (dotnet tool)")
    fi
fi

# ──────────────────────────────────────────────────────────────────
# EXTRAS - Direct downloads (installed from the publisher, not Homebrew)
# Four shapes live here. A vendor .pkg run through `installer` (Microsoft
# Edge, where the cask just wraps the same .pkg but adds an extra layer of
# staleness), a release tarball whose binaries are copied into
# ~/.local/bin (Verible, which has no working Homebrew source at all), a
# release tarball kept whole behind a launcher (GHDL, which needs its own
# libraries beside it), and Python source pinned to one commit (MCY, which
# publishes no release).
# ─────────────────────────────────────────────────────────────────────
section "Installing Extras (Direct Downloads)"

if $SKIP_EXTRAS; then
    warn "Skipping extras (--skip-extras)"
else
    HOST_ARCH="$(uname -m)"

    # Verible - SystemVerilog parser, linter and formatter. It is an EXTRA
    # rather than a formula because it has no working Homebrew source of any
    # kind. The only tap that ever carried it, chipsalliance/verible, is dead:
    # last commit 2025-07-14, and its formula still calls
    # `depends_on macos: :catalina`, which Homebrew 6.x disabled outright.
    #
    # The consequence was worse than one package failing to install. Homebrew
    # loads every tapped formula whenever it enumerates them, so the dead tap
    # produced `Error: Failed to import` on EVERY brew command that touches the
    # formula list - including `brew install --cask` for something completely
    # unrelated. An abandoned tap is not a dormant dependency; it is a standing
    # fault in every later brew invocation. That is why it was dropped from
    # TAPS on 2026-09-06 rather than pinned, patched or version-locked.
    #
    # The upstream release is also far newer than that tap could build:
    # v0.0-4163 (2026-09-01) against the v0.0-3946 (2025-02-17) the formula
    # pinned, and it is native arm64 - verified after install, not assumed.
    VERIBLE_PROBE="verible-verilog-lint"
    VERIBLE_API="https://api.github.com/repos/chipsalliance/verible/releases/latest"
    VERIBLE_INSTALLED=""
    VERIBLE_LATEST=""
    VERIBLE_URL=""
    VERIBLE_JSON=""

    # A Mac that ran an older revision of this script still has verible under
    # $BREW_PREFIX/bin, which precedes ~/.local/bin on PATH and would shadow
    # whatever lands below. Retire the Homebrew copy and the tap first, so the
    # migration is idempotent instead of half-applied.
    if brew list --formula 2>/dev/null | grep -qx verible; then
        if $DRY_RUN; then
            info "[DRY RUN] Would uninstall the Homebrew verible (superseded by the release tarball)"
        else
            info "Migrating verible off the dead chipsalliance tap"
            brew uninstall --force verible >/dev/null 2>&1 || true
        fi
    fi
    if brew tap 2>/dev/null | grep -qix "chipsalliance/verible"; then
        if $DRY_RUN; then
            info "[DRY RUN] Would untap chipsalliance/verible (dead upstream)"
        else
            brew untap chipsalliance/verible >/dev/null 2>&1 \
                && success "untapped chipsalliance/verible (dead upstream)" \
                || warn "Could not untap chipsalliance/verible"
        fi
    fi

    if command -v "$VERIBLE_PROBE" >/dev/null 2>&1; then
        VERIBLE_INSTALLED="$("$VERIBLE_PROBE" --version 2>/dev/null | awk '/^Version/{print $2; exit}')"
    fi

    if command -v jq >/dev/null 2>&1; then
        VERIBLE_JSON="$(curl -fsSL --max-time 20 "$VERIBLE_API" 2>/dev/null || true)"
        if [ -n "$VERIBLE_JSON" ]; then
            VERIBLE_LATEST="$(printf '%s' "$VERIBLE_JSON" | jq -r '.tag_name // empty' 2>/dev/null || true)"
            # The macOS asset is the only one with no architecture in its name;
            # the Linux ones are split arm64/x86_64. Match on the suffix rather
            # than the full filename, which carries the version.
            VERIBLE_URL="$(printf '%s' "$VERIBLE_JSON" \
                | jq -r '.assets[] | select(.name | endswith("macOS.tar.gz")) | .browser_download_url' 2>/dev/null \
                | head -1 || true)"
        fi
    else
        warn "jq not available - cannot query the verible release API"
    fi

    if [ -n "$VERIBLE_URL" ]; then
        install_binaries_from_tarball \
            "Verible" \
            "$VERIBLE_URL" \
            "$VERIBLE_PROBE" \
            "$VERIBLE_INSTALLED" \
            "$VERIBLE_LATEST"
    elif [ -n "$VERIBLE_INSTALLED" ]; then
        info "Could not reach the verible release API - keeping the installed $VERIBLE_INSTALLED"
        (( SKIPPED_COUNT++ )) || true
    else
        warn "Could not resolve a verible macOS release asset - verible not installed"
        FAILED_ITEMS+=("Verible (no macOS release asset resolved)")
    fi

    # GHDL - VHDL compiler and simulator, from the project's own release.
    # Homebrew disabled the ghdl cask on 2026-09-01 because the binary fails
    # its Gatekeeper check: it is signed ad hoc rather than with an Apple
    # Developer ID. A file fetched with curl carries no quarantine mark, so it
    # runs without any security setting being changed. The archive is checked
    # against the SHA-256 GitHub publishes for it. The tree stays whole,
    # because ghdl looks for its VHDL libraries beside its own binary.
    GHDL_HOME="$HOME/.local/share/ghdl"
    GHDL_BIN="$HOME/.local/bin/ghdl"
    GHDL_INSTALLED="" GHDL_LATEST="" GHDL_URL="" GHDL_SHA=""
    if [ -x "$GHDL_BIN" ]; then
        GHDL_INSTALLED="$("$GHDL_BIN" --version 2>/dev/null | awk 'NR==1 {print $2}' || true)"
    fi
    if [ "$HOST_ARCH" != "arm64" ]; then
        info "GHDL publishes no Intel Mac build - skipping"
    elif ! command -v jq >/dev/null 2>&1; then
        warn "jq not available - cannot query the GHDL release API"
        FAILED_ITEMS+=("GHDL (jq missing)")
    else
        GHDL_JSON="$(curl -fsSL --max-time 20 "https://api.github.com/repos/ghdl/ghdl/releases/latest" 2>/dev/null || true)"
        GHDL_LATEST="$(printf '%s' "$GHDL_JSON" | jq -r '.tag_name // empty | ltrimstr("v")' 2>/dev/null || true)"
        # Each build names the macOS it was made on. Take the newest one that
        # is not newer than this Mac.
        GHDL_ASSET="$(printf '%s' "$GHDL_JSON" | jq -r --argjson os "$(sw_vers -productVersion | cut -d. -f1)" '
            [.assets[]
             | (.name | capture("^ghdl-llvm-[0-9.]+-macos(?<v>[0-9]+)-aarch64\\.tar\\.gz$")) as $m
             | {v: ($m.v | tonumber), url: .browser_download_url, sha: ((.digest // "") | ltrimstr("sha256:"))}
             | select(.v <= $os)]
            | sort_by(.v) | last // empty | "\(.url) \(.sha)"' 2>/dev/null || true)"
        GHDL_URL="${GHDL_ASSET%% *}"
        GHDL_SHA="${GHDL_ASSET##* }"

        if [ -n "$GHDL_INSTALLED" ] && [ "$GHDL_INSTALLED" = "$GHDL_LATEST" ]; then
            success "GHDL (already installed, $GHDL_INSTALLED up to date)"
            (( SKIPPED_COUNT++ )) || true
        elif [ -n "$GHDL_INSTALLED" ] && [ -z "$GHDL_LATEST" ]; then
            info "Could not reach the GHDL release API - keeping the installed $GHDL_INSTALLED"
            (( SKIPPED_COUNT++ )) || true
        elif [ -z "$GHDL_URL" ] || [ -z "$GHDL_SHA" ]; then
            warn "Could not resolve a GHDL macOS build with a checksum - GHDL not installed"
            FAILED_ITEMS+=("GHDL (no macOS release asset resolved)")
        elif $DRY_RUN; then
            info "[DRY RUN] Would install GHDL $GHDL_LATEST from $GHDL_URL"
        else
            info "Installing GHDL $GHDL_LATEST"
            GHDL_TMP="$(mktemp -d)"
            mkdir -p "$GHDL_TMP/tree" "$HOME/.local/share" "$HOME/.local/bin"
            if curl -fsSL --retry 3 -o "$GHDL_TMP/ghdl.tar.gz" "$GHDL_URL" \
                && printf '%s  %s\n' "$GHDL_SHA" "$GHDL_TMP/ghdl.tar.gz" | shasum -a 256 -c - >/dev/null \
                && tar -xzf "$GHDL_TMP/ghdl.tar.gz" -C "$GHDL_TMP/tree" --strip-components 1 \
                && "$GHDL_TMP/tree/bin/ghdl" --version >/dev/null 2>&1 \
                && rm -rf "$GHDL_HOME" \
                && mv "$GHDL_TMP/tree" "$GHDL_HOME" \
                && printf '#!/bin/sh\nexec "$HOME/.local/share/ghdl/bin/ghdl" "$@"\n' > "$GHDL_BIN" \
                && chmod 755 "$GHDL_BIN"; then
                success "GHDL $GHDL_LATEST"
                (( INSTALLED_COUNT++ )) || true
            else
                warn "GHDL failed to download, match its checksum or run"
                FAILED_ITEMS+=("GHDL (install)")
            fi
            rm -rf "$GHDL_TMP"
        fi
    fi

    # MCY - mutation coverage with Yosys. Not in Homebrew, and the project
    # publishes no release, so the source is pinned to the commit tested here;
    # change MCY_COMMIT to move it. Only the command line and the web
    # dashboard are installed, not the Qt window. Both are Python, run from an
    # environment of their own on a uv-managed Python.
    MCY_COMMIT="5a2cad0cbefceb7f23051c08348bd23128fd1046"
    MCY_HOME="$HOME/.local/share/mcy"
    if [ -x "$HOME/.local/bin/mcy" ] && [ "$(cat "$MCY_HOME/commit" 2>/dev/null || true)" = "$MCY_COMMIT" ]; then
        success "MCY (already installed at ${MCY_COMMIT:0:8})"
        (( SKIPPED_COUNT++ )) || true
    elif $DRY_RUN; then
        info "[DRY RUN] Would install MCY at ${MCY_COMMIT:0:8} from github.com/YosysHQ/mcy"
    elif ! command -v uv >/dev/null 2>&1; then
        warn "uv not found - MCY not installed"
        FAILED_ITEMS+=("MCY (uv missing)")
    else
        info "Installing MCY at ${MCY_COMMIT:0:8}"
        MCY_TMP="$(mktemp -d)"
        mkdir -p "$MCY_TMP/src" "$HOME/.local/share" "$HOME/.local/bin"
        if curl -fsSL --retry 3 -o "$MCY_TMP/mcy.tar.gz" "https://github.com/YosysHQ/mcy/archive/$MCY_COMMIT.tar.gz" \
            && tar -xzf "$MCY_TMP/mcy.tar.gz" -C "$MCY_TMP/src" --strip-components 1 \
            && rm -rf "$MCY_HOME" \
            && mkdir -p "$MCY_HOME" \
            && cp -R "$MCY_TMP/src/dash" "$MCY_TMP/src/scripts" "$MCY_HOME/" \
            && uv venv --quiet --managed-python "$MCY_HOME/venv" \
            && uv pip install --quiet --python "$MCY_HOME/venv/bin/python" click flask \
            && { printf '#!%s\n' "$MCY_HOME/venv/bin/python"; tail -n +2 "$MCY_TMP/src/mcy.py"; } > "$HOME/.local/bin/mcy" \
            && { printf '#!%s\n' "$MCY_HOME/venv/bin/python"; tail -n +2 "$MCY_TMP/src/mcy-dash.py"; } > "$HOME/.local/bin/mcy-dash" \
            && chmod 755 "$HOME/.local/bin/mcy" "$HOME/.local/bin/mcy-dash" \
            && "$HOME/.local/bin/mcy" --help >/dev/null 2>&1; then
            printf '%s\n' "$MCY_COMMIT" > "$MCY_HOME/commit"
            success "MCY ${MCY_COMMIT:0:8}"
            (( INSTALLED_COUNT++ )) || true
        else
            warn "MCY failed to download or run"
            FAILED_ITEMS+=("MCY (install)")
        fi
        rm -rf "$MCY_TMP"
    fi

    # Microsoft Edge - fetched from Microsoft's EdgeUpdates JSON API, which
    # is the only source here that names the architecture it is handing you.
    # The fwlink redirector (linkid=2069148) advertises itself as the
    # canonical "latest" Edge .pkg but serves an x86_64-only build, so an
    # Apple Silicon Mac installing from it ends up running Edge under
    # Rosetta. That is the failure this section exists to prevent, so on an
    # arm64 host fwlink is not used at all: if the API cannot be reached, or
    # cannot name a universal build, Edge is SKIPPED and reported rather than
    # installed wrong. A browser missing until the next run is a smaller
    # problem than a browser silently emulated. On Intel hosts there is no
    # such hazard and fwlink remains a fine fallback.
    EDGE_APP="/Applications/Microsoft Edge.app"
    EDGE_EXE="$EDGE_APP/Contents/MacOS/Microsoft Edge"
    EDGE_FWLINK="https://go.microsoft.com/fwlink/?linkid=2069148"
    EDGE_API="https://edgeupdates.microsoft.com/api/products"
    EDGE_INSTALLED=""
    EDGE_LATEST=""
    EDGE_URL=""

    # Describe what is on disk as "<version> (<arch>)" so install_pkg_from_url
    # catches BOTH a stale version (compared as a version, so a newer build
    # is left alone) and a wrong-architecture build (the "(<arch>)" tag must
    # match exactly). Architecture comes from `lipo -archs`, which
    # prints a single line ("x86_64 arm64" for a universal binary). Do not
    # use `file` here: its output for a universal binary spans three lines,
    # and the middle one ends in the exact string "Mach-O 64-bit executable
    # x86_64", which makes a correctly-installed universal build look
    # Intel-only and provokes a pointless reinstall on every run.
    if [ -d "$EDGE_APP" ]; then
        EDGE_VER="$(defaults read "$EDGE_APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || true)"
        case "$(lipo -archs "$EDGE_EXE" 2>/dev/null || echo unknown)" in
            *arm64*) EDGE_ARCH="native"  ;;
            *x86_64) EDGE_ARCH="x86_64"  ;;
            *)       EDGE_ARCH="unknown" ;;
        esac
        EDGE_INSTALLED="${EDGE_VER:-unknown} ($EDGE_ARCH)"
    fi

    # Ask the API for the stable macOS universal build, and read the version
    # string and the .pkg URL off ONE release object so they cannot disagree.
    # The feed lists several Stable releases, not always with installers
    # attached: on 2026-09-13 it named 152.0.4191.53 first with an empty
    # Artifacts list, then 153.0.4234.32 with the pkg. Two separate
    # "first match" queries paired 152's version with 153's URL, so a Mac
    # already on 153 was told it was stale. Hence: only releases that carry
    # a pkg, ordered by version number rather than by where the API happens
    # to list them, and the highest one wins.
    if command -v jq >/dev/null 2>&1; then
        EDGE_API_JSON="$(curl -fsSL --max-time 10 "$EDGE_API" 2>/dev/null || true)"
        if [ -n "$EDGE_API_JSON" ]; then
            EDGE_RELEASE="$(printf '%s' "$EDGE_API_JSON" | jq -r '
                [ .[] | select(.Product == "Stable") | .Releases[]
                  | select(.Platform == "MacOS" and .Architecture == "universal")
                  | { version: .ProductVersion,
                      url: ([ .Artifacts[]? | select(.ArtifactName == "pkg") | .Location ][0]) }
                  | select((.version // "") != "" and (.url // "") != "") ]
                | sort_by(.version | split(".") | map(tonumber? // 0))
                | last // empty
                | [.version, .url] | @tsv' 2>/dev/null || true)"
            if [ -n "$EDGE_RELEASE" ]; then
                EDGE_LATEST_VER="${EDGE_RELEASE%%$'\t'*}"
                EDGE_URL="${EDGE_RELEASE#*$'\t'}"
                EDGE_LATEST="$EDGE_LATEST_VER (native)"
            fi
        fi
    else
        warn "jq not available - cannot query the EdgeUpdates API for the universal build"
    fi

    if [ -n "$EDGE_URL" ] && [ -n "$EDGE_LATEST" ]; then
        install_pkg_from_url \
            "$EDGE_APP" \
            "Microsoft Edge" \
            "$EDGE_URL" \
            "$EDGE_INSTALLED" \
            "$EDGE_LATEST"
    elif [ "$HOST_ARCH" = "arm64" ]; then
        warn "EdgeUpdates API did not yield a universal build - refusing the x86_64 fwlink installer on Apple Silicon"
        warn "Edge left as-is; rerun once $EDGE_API is reachable"
        FAILED_ITEMS+=("Microsoft Edge (no universal build resolved; Intel fallback refused)")
    else
        info "EdgeUpdates API unavailable - falling back to the fwlink installer (no arch hazard on Intel)"
        install_pkg_from_url \
            "$EDGE_APP" \
            "Microsoft Edge" \
            "$EDGE_FWLINK" \
            "$EDGE_INSTALLED" \
            ""
    fi

    # Confirm what actually landed. The whole point of the section is the
    # architecture, so verify it rather than trusting that the .pkg the API
    # named was the one it described.
    if ! $DRY_RUN && [ "$HOST_ARCH" = "arm64" ] && [ -d "$EDGE_APP" ]; then
        if lipo -archs "$EDGE_EXE" 2>/dev/null | grep -q 'arm64'; then
            success "Microsoft Edge is a native arm64 build"
        else
            warn "Microsoft Edge on disk is still x86_64-only - it will run under Rosetta"
            FAILED_ITEMS+=("Microsoft Edge (installed build is not native arm64)")
        fi
    fi

fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: SHELL SETUP
# ─────────────────────────────────────────────────────────────────────
if $SKIP_SHELL; then
    section "Post-Install: Shell Configuration"
    warn "Skipping shell configuration (--skip-shell)"
else

section "Post-Install: Shell Configuration"

BREW_BASH="$BREW_PREFIX/bin/bash"
BREW_ZSH="$BREW_PREFIX/bin/zsh"

# Add Homebrew bash and zsh to /etc/shells if not already there
if [ -f "$BREW_BASH" ] && ! grep -qF "$BREW_BASH" /etc/shells; then
    if $DRY_RUN; then
        info "[DRY RUN] Would add $BREW_BASH to /etc/shells"
    else
        info "Adding Homebrew bash to /etc/shells (requires password)..."
        echo "$BREW_BASH" | sudo tee -a /etc/shells >/dev/null
        success "Added $BREW_BASH to /etc/shells"
    fi
fi

if [ -f "$BREW_ZSH" ] && ! grep -qF "$BREW_ZSH" /etc/shells; then
    if $DRY_RUN; then
        info "[DRY RUN] Would add $BREW_ZSH to /etc/shells"
    else
        info "Adding Homebrew zsh to /etc/shells (requires password)..."
        echo "$BREW_ZSH" | sudo tee -a /etc/shells >/dev/null
        success "Added $BREW_ZSH to /etc/shells"
    fi
fi

# Set Homebrew zsh as default shell
if [ -f "$BREW_ZSH" ]; then
    CURRENT_SHELL="$(dscl . -read /Users/"$USER" UserShell | awk '{print $2}')"
    if [ "$CURRENT_SHELL" != "$BREW_ZSH" ]; then
        if $DRY_RUN; then
            info "[DRY RUN] Would chsh to $BREW_ZSH"
        else
            info "Changing default shell to Homebrew zsh (requires password)..."
            chsh -s "$BREW_ZSH"
            success "Default shell changed to $BREW_ZSH"
        fi
    else
        success "Default shell is already $BREW_ZSH"
    fi
fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: GIT LFS
# ─────────────────────────────────────────────────────────────────────
section "Post-Install: Git LFS"

if command -v git-lfs &>/dev/null; then
    run git lfs install
    success "Git LFS initialized"
else
    warn "git-lfs not found - skipping"
fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: GIT GLOBAL CONFIG
# ─────────────────────────────────────────────────────────────────────
section "Post-Install: Git Global Config"

if $DRY_RUN; then
    info "[DRY RUN] Would prompt for git user.name/user.email and set defaults"
else
    CURRENT_GIT_NAME="$(git config --global user.name 2>/dev/null || echo "")"
    CURRENT_GIT_EMAIL="$(git config --global user.email 2>/dev/null || echo "")"

    if [ -n "$CURRENT_GIT_NAME" ] && [ -n "$CURRENT_GIT_EMAIL" ]; then
        info "Git is already configured:"
        echo "    Name:  $CURRENT_GIT_NAME"
        echo "    Email: $CURRENT_GIT_EMAIL"
        echo ""
        read -r -p "    Do you want to change these? [y/N] " change_git
        if [[ "$change_git" =~ ^[Yy]$ ]]; then
            CURRENT_GIT_NAME=""
            CURRENT_GIT_EMAIL=""
        else
            success "Git global config unchanged"
        fi
    fi

    if [ -z "$CURRENT_GIT_NAME" ]; then
        echo ""
        read -r -p "    Enter your full name for Git (e.g. Your Name): " git_name
        if [ -n "$git_name" ]; then
            git config --global user.name "$git_name"
            success "Git user.name set to: $git_name"
        else
            warn "No name entered - skipping git user.name"
        fi
    fi

    if [ -z "$CURRENT_GIT_EMAIL" ]; then
        read -r -p "    Enter your email for Git (e.g. you@example.com): " git_email
        if [ -n "$git_email" ]; then
            git config --global user.email "$git_email"
            success "Git user.email set to: $git_email"
        else
            warn "No email entered - skipping git user.email"
        fi
    fi

    # Set sensible defaults only if the user hasn't already chosen otherwise.
    # 'git config --get' returns nonzero when the key is unset; that's our signal.
    set_git_default() {
        local key="$1" value="$2"
        if ! git config --global --get "$key" >/dev/null 2>&1; then
            git config --global "$key" "$value"
            info "Set git $key=$value"
        fi
    }
    set_git_default init.defaultBranch main
    set_git_default pull.rebase false
    set_git_default core.autocrlf input
    success "Git defaults checked"
fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: GITHUB CLI AUTHENTICATION
# ─────────────────────────────────────────────────────────────────────
#
# Installing gh is not the same as being able to use it. The formulae step
# above puts the binary on the machine; this step logs it in and, critically,
# runs 'gh auth setup-git' so that git itself can authenticate to GitHub over
# HTTPS. Without that last part a machine looks completely set up and still
# cannot clone a private repo or push to one.
#
# The logic lives in a github-setup.sh kept outside this repository rather
# than here, so that this script, a bootstrap script and a bare machine with
# no clone at all run the same code. When mac-setup.sh runs from a clone of
# this repository on its own, that file is simply absent and the step
# reports itself skipped instead of failing.
#
# Note on interactivity: everything above runs with stdout redirected into a
# tee (see the LOGGING section), which makes stdout a pipe. gh treats a piped
# stdout as non-interactive and refuses to prompt. github-setup.sh handles that
# by binding its interactive I/O to /dev/tty, which also keeps the OAuth
# exchange out of the log file on disk. Do not "simplify" that away.
section "Post-Install: GitHub CLI"

if $SKIP_GITHUB; then
    warn "Skipping GitHub CLI setup (--skip-github)"
else
    MAC_SETUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    GITHUB_SETUP="$MAC_SETUP_DIR/../../Utilities/github-setup.sh"
    # Where this folder sits in a larger repository's Utilities/, the sibling
    # script is one level up. Check that spelling first, then the flatter one
    # in case this folder is ever relocated.
    [ -f "$GITHUB_SETUP" ] || GITHUB_SETUP="$MAC_SETUP_DIR/../github-setup.sh"

    if [ ! -f "$GITHUB_SETUP" ]; then
        info "github-setup.sh not found next to this script - skipping GitHub auth"
        info "  (expected when this repository is cloned on its own)"
        (( SKIPPED_COUNT++ )) || true
    elif $DRY_RUN; then
        info "[DRY RUN] Would run: $GITHUB_SETUP --dry-run"
        bash "$GITHUB_SETUP" --dry-run || true
    else
        if bash "$GITHUB_SETUP"; then
            success "GitHub CLI authenticated and git credential helper configured"
        else
            # github-setup.sh exits non-zero while anything still needs a
            # human. That is a reportable outcome, not a reason to abort the
            # rest of the machine setup.
            warn "GitHub setup left something for you - see the items listed above"
            FAILED_ITEMS+=("GitHub CLI auth (see github-setup output)")
        fi
    fi
fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: RUST
# ─────────────────────────────────────────────────────────────────────
section "Post-Install: Rust Toolchain"

# The Homebrew rustup formula NO LONGER SHIPS rustup-init - `brew info rustup`
# says so in as many words. This block looked for it at
# $BREW_PREFIX/opt/rustup/bin/rustup-init until 2026-08-29, never found it, and
# warned and skipped on every single run. That warning was the only symptom of
# a toolchain that was never being set up by this script at all.
#
# The modern formula ships `rustup` itself, keg-only. Presence of a default
# toolchain is the right question, and `rustup default` answers it directly:
# it prints the active toolchain, or fails when none is set.
RUSTUP_BIN="$BREW_PREFIX/opt/rustup/bin/rustup"
if [ -x "$RUSTUP_BIN" ]; then
    if "$RUSTUP_BIN" default >/dev/null 2>&1; then
        success "Rust toolchain already initialized ($("$RUSTUP_BIN" default 2>/dev/null))"
        (( SKIPPED_COUNT++ )) || true
    elif $DRY_RUN; then
        info "[DRY RUN] Would run rustup default stable"
    else
        info "Installing the stable Rust toolchain via rustup..."
        if "$RUSTUP_BIN" default stable; then
            success "Rust toolchain installed"
            (( INSTALLED_COUNT++ )) || true
        else
            warn "rustup could not install the stable toolchain"
            FAILED_ITEMS+=("rust toolchain (rustup)")
        fi
    fi
else
    warn "rustup not found at $RUSTUP_BIN - skipping Rust setup"
    FAILED_ITEMS+=("rust toolchain (rustup missing)")
fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: FZF KEY BINDINGS & COMPLETION
# ─────────────────────────────────────────────────────────────────────
section "Post-Install: fzf Key Bindings"

FZF_INSTALL="$BREW_PREFIX/opt/fzf/install"
if [ -f "$FZF_INSTALL" ]; then
    # --no-update-rc: the fzf plugin in OH-MY-ZSH-CONFIG loads the key bindings,
    # so the installer must not add a second loader to ~/.zshrc.
    if $DRY_RUN; then
        info "[DRY RUN] Would run $FZF_INSTALL --all --no-bash --no-fish --key-bindings --completion --no-update-rc"
    else
        info "Installing fzf key bindings and fuzzy completion..."
        "$FZF_INSTALL" --all --no-bash --no-fish --key-bindings --completion --no-update-rc
        success "fzf key bindings installed"
    fi
else
    warn "fzf install script not found - skipping"
fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: MacTeX PATH
# ─────────────────────────────────────────────────────────────────────
section "Post-Install: MacTeX PATH"

# The MacTeX PATH is wired into ~/.zsh_paths below, so future shells pick it up
# automatically. Nothing to do for the current process - this section just
# verifies the install completed.
if [ -d "/Library/TeX/texbin" ]; then
    success "MacTeX detected at /Library/TeX/texbin (PATH configured via ~/.zsh_paths)"
else
    warn "MacTeX texbin not found - it may still be installing in the background"
fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: OH MY ZSH
# ─────────────────────────────────────────────────────────────────────
section "Post-Install: Oh My Zsh"

if [ ! -d "$HOME/.oh-my-zsh" ]; then
    if $DRY_RUN; then
        info "[DRY RUN] Would install Oh My Zsh (unattended)"
    else
        info "Installing Oh My Zsh (unattended)..."
        RUNZSH=no KEEP_ZSHRC=yes sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
        success "Oh My Zsh installed"
    fi
else
    success "Oh My Zsh already installed"
fi

ZSH_CUSTOM="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: POWERLEVEL10K THEME
# ─────────────────────────────────────────────────────────────────────
section "Post-Install: Powerlevel10k Theme"

P10K_DIR="$ZSH_CUSTOM/themes/powerlevel10k"
if [ ! -d "$P10K_DIR" ]; then
    if $DRY_RUN; then
        info "[DRY RUN] Would git clone Powerlevel10k -> $P10K_DIR"
    else
        info "Cloning Powerlevel10k..."
        git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "$P10K_DIR"
        success "Powerlevel10k installed"
    fi
else
    success "Powerlevel10k already installed"
fi

# The prompt's settings: the reference Mac's ~/.p10k.zsh, shipped beside this
# script as p10k.zsh. Copied from there, or downloaded from the public repo when
# the script runs on its own, and only when ~/.p10k.zsh does not exist yet.
P10K_CONFIG="$HOME/.p10k.zsh"
P10K_SHIPPED="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/p10k.zsh"
P10K_URL="https://raw.githubusercontent.com/anirbanchakraborty-dev/Post-Mac-Setup/main/p10k.zsh"
if [ -e "$P10K_CONFIG" ]; then
    success "~/.p10k.zsh already present - left as it is"
elif $DRY_RUN; then
    info "[DRY RUN] Would install ~/.p10k.zsh"
elif [ -f "$P10K_SHIPPED" ]; then
    cp "$P10K_SHIPPED" "$P10K_CONFIG"
    success "Installed ~/.p10k.zsh from $P10K_SHIPPED"
elif curl -fsSL "$P10K_URL" -o "$P10K_CONFIG.download"; then
    mv "$P10K_CONFIG.download" "$P10K_CONFIG"
    success "Installed ~/.p10k.zsh from $P10K_URL"
else
    rm -f "$P10K_CONFIG.download"
    warn "Could not download $P10K_URL - Powerlevel10k will ask its own questions"
    FAILED_ITEMS+=("~/.p10k.zsh (download failed)")
fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: ZSH PLUGINS
# ─────────────────────────────────────────────────────────────────────
section "Post-Install: Zsh Plugins"

# Each entry: "plugin-name git-url"
ZSH_PLUGINS=(
    "zsh-autosuggestions     https://github.com/zsh-users/zsh-autosuggestions.git"
    "zsh-syntax-highlighting https://github.com/zsh-users/zsh-syntax-highlighting.git"
    "zsh-completions         https://github.com/zsh-users/zsh-completions.git"
)
for entry in "${ZSH_PLUGINS[@]}"; do
    read -r plugin_name plugin_url <<<"$entry"
    plugin_dir="$ZSH_CUSTOM/plugins/$plugin_name"
    if [ -d "$plugin_dir" ]; then
        success "$plugin_name already installed"
    elif $DRY_RUN; then
        info "[DRY RUN] Would git clone $plugin_url -> $plugin_dir"
    else
        info "Cloning $plugin_name..."
        if git clone --depth=1 "$plugin_url" "$plugin_dir"; then
            success "$plugin_name installed"
        else
            warn "Failed to clone $plugin_name"
            FAILED_ITEMS+=("$plugin_name")
        fi
    fi
done

# ─────────────────────────────────────────────────────────────────────
# UPDATE SHELL CONFIG FILES
# Preserves existing content in all files using marker-based injection.
# Structure:
#   ~/.zsh_paths   - PATH exports, env variables
#   ~/.zsh_aliases - aliases and shell shortcuts
#   ~/.zshrc       - sources both + Oh My Zsh + plugins
# ─────────────────────────────────────────────────────────────────────
section "Updating Shell Config Files (preserving your existing config)"

ZSHRC="$HOME/.zshrc"
ZSH_PATHS="$HOME/.zsh_paths"
ZSH_ALIASES="$HOME/.zsh_aliases"
ZSHENV="$HOME/.zshenv"
ZPROFILE="$HOME/.zprofile"

if $DRY_RUN; then
    info "[DRY RUN] Would back up and inject managed blocks into:"
    echo "    $ZSH_PATHS, $ZSH_ALIASES, $ZSHRC, $ZSHENV, $ZPROFILE"
else

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

# Back up any existing files
for f in "$ZSHRC" "$ZSH_PATHS" "$ZSH_ALIASES" "$ZSHENV" "$ZPROFILE"; do
    if [ -f "$f" ]; then
        cp "$f" "${f}.backup.${TIMESTAMP}"
        info "Backed up $(basename "$f") to $(basename "${f}.backup.${TIMESTAMP}")"
    else
        touch "$f"
    fi
done

# ── Helper: inject a block between markers into a given file ─────────
# Usage: inject_block "FILE" "BLOCK_ID" "content"
inject_block() {
    local target_file="$1"
    local block_id="$2"
    local content="$3"
    local begin_marker="### BEGIN $block_id (managed by mac-setup.sh - do not edit)"
    local end_marker="### END $block_id"

    if grep -qF "$begin_marker" "$target_file" 2>/dev/null; then
        # Block exists - replace its content.
        # Write new content to a temp file so awk can read it
        # (awk -v can't handle multi-line strings).
        local content_file tmpfile
        content_file="$(mktemp)"
        tmpfile="$(mktemp)"
        printf '%s\n' "$content" > "$content_file"
        awk -v bm="$begin_marker" -v em="$end_marker" -v cf="$content_file" '
            $0 == bm { print; while ((getline line < cf) > 0) print line; close(cf); skip=1; next }
            $0 == em  { skip=0; print; next }
            !skip     { print }
        ' "$target_file" > "$tmpfile"
        mv "$tmpfile" "$target_file"
        rm -f "$content_file"
    else
        # Block doesn't exist - append it
        {
            echo ""
            echo "$begin_marker"
            echo "$content"
            echo "$end_marker"
        } >> "$target_file"
    fi
}

# ── Helper: inject a block that MUST be at the very top of a file ────
inject_block_top() {
    local target_file="$1"
    local block_id="$2"
    local content="$3"
    local begin_marker="### BEGIN $block_id (managed by mac-setup.sh - do not edit)"
    local end_marker="### END $block_id"

    # Remove existing block if present
    if grep -qF "$begin_marker" "$target_file" 2>/dev/null; then
        local tmpfile
        tmpfile="$(mktemp)"
        awk -v bm="$begin_marker" -v em="$end_marker" '
            $0 == bm { skip=1; next }
            $0 == em { skip=0; next }
            !skip { print }
        ' "$target_file" > "$tmpfile"
        mv "$tmpfile" "$target_file"
    fi

    # Prepend to top
    local tmpfile
    tmpfile="$(mktemp)"
    {
        echo "$begin_marker"
        echo "$content"
        echo "$end_marker"
        echo ""
        cat "$target_file"
    } > "$tmpfile"
    mv "$tmpfile" "$target_file"
}

# ── Helper: remove a block this script no longer writes ──────────────
# Usage: remove_block "FILE" "BLOCK_ID"
remove_block() {
    local target_file="$1"
    local block_id="$2"
    local begin_marker="### BEGIN $block_id (managed by mac-setup.sh - do not edit)"
    local end_marker="### END $block_id"

    grep -qF "$begin_marker" "$target_file" 2>/dev/null || return 0
    local tmpfile
    tmpfile="$(mktemp)"
    awk -v bm="$begin_marker" -v em="$end_marker" '
        $0 == bm { skip=1; next }
        $0 == em { skip=0; next }
        !skip { print }
    ' "$target_file" > "$tmpfile"
    mv "$tmpfile" "$target_file"
}

# ═════════════════════════════════════════════════════════════════════
#  FILE 1: ~/.zsh_paths - PATH exports and environment variables
# ═════════════════════════════════════════════════════════════════════
info "Configuring ~/.zsh_paths ..."

inject_block "$ZSH_PATHS" "HOMEBREW-ENV" \
'# Keep PATH free of duplicates. zsh ties the path array to PATH, and
# typeset -U makes it unique-on-assignment, keeping the FIRST occurrence.
# That ordering is what makes it safe here: the prepends further down
# deliberately put Homebrew, coreutils and TeX ahead of the system copies,
# while brew shellenv (also run from ~/.zprofile) and the macOS path_helper
# each add some of them again lower down. Without this, /opt/homebrew/bin,
# /opt/homebrew/sbin and /Library/TeX/texbin each appeared twice in every
# interactive shell. Deduping keeps the intended winner and drops the echo.
# NOTE: keep this comment free of apostrophes - the whole block is a
# single-quoted bash string and one apostrophe ends it.
typeset -U path PATH

# Homebrew shell environment (Apple Silicon vs Intel).
#
# Guarded on HOMEBREW_PREFIX, which brew shellenv exports itself, so the whole
# block is skipped on the second and third sourcing of this file. That matters
# because the file is now loaded three times for a login shell - from ~/.zshenv,
# then ~/.zprofile, then ~/.zshrc - and brew shellenv costs about 8ms with brew
# --prefix another 6ms. The guard also lets HOMEBREW_PREFIX stand in for that
# separate prefix call, removing it entirely. Re-sourcing still restores PATH
# ordering, because the prepends below need only BREW_PREFIX, not a fresh
# shellenv run.
if [[ -z "$HOMEBREW_PREFIX" ]]; then
  if [[ -f /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [[ -f /usr/local/bin/brew ]]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi
fi
BREW_PREFIX="${HOMEBREW_PREFIX:-/opt/homebrew}"

# Safety net: guarantee the system directories are on PATH.
#
# brew shellenv does not prepend any more - it re-runs path_helper with
# PATH_HELPER_ROOT set to the Homebrew prefix, and path_helper REBUILDS PATH
# rather than extending it. It recovers the previous entries from the PATH it
# inherits, so in a shell started with no PATH in its environment at all
# (env -i, some daemons and CI runners) the subprocess sees nothing to recover,
# the rebuild drops /usr/bin and /bin, and even grep stops resolving. This did
# not surface while the file was sourced only from ~/.zshrc, because an
# interactive shell always had a populated PATH by then; sourcing it from
# ~/.zshenv exposed it. Appending costs nothing in the normal case, since
# typeset -U keeps the first occurrence and drops these as duplicates.
path+=(/usr/bin /bin /usr/sbin /sbin)'

inject_block "$ZSH_PATHS" "PATH-OVERRIDES" \
'# Prefer Homebrew binaries over system defaults (git, python, coreutils, curl)
export PATH="$BREW_PREFIX/bin:$BREW_PREFIX/sbin:$PATH"

# GNU coreutils (use ls instead of gls, etc.)
export PATH="$BREW_PREFIX/opt/coreutils/libexec/gnubin:$PATH"
export MANPATH="$BREW_PREFIX/opt/coreutils/libexec/gnuman:${MANPATH:-}"

# curl (keg-only: Homebrew will not symlink it into bin, because macOS ships
# its own. Without this line the "prefer Homebrew" comment above is false for
# curl and /usr/bin/curl keeps winning.)
#
# Trade-off: the Homebrew build links OpenSSL and reads its own CA bundle,
# not the macOS Keychain. A root installed the normal macOS way (an internal
# corporate CA, a TLS-inspecting proxy) is trusted by /usr/bin/curl and NOT
# by this one, which fails with "SSL certificate problem: unable to get local
# issuer certificate". Pass --ca-native to fall back to the Keychain, or drop
# this line if that ever bites.
# NOTE: keep this comment free of apostrophes - the whole block is a
# single-quoted bash string and one apostrophe ends it.
export PATH="$BREW_PREFIX/opt/curl/bin:$PATH"

# LLVM (clang, clang++, clang-tidy, lldb, and the llvm-* tools). Note that
# lld is NOT in this keg despite the formula name - it ships separately now,
# so run brew install lld if a build wants the LLVM linker.
#
# This deliberately makes Homebrew clang win over /usr/bin/clang, shadowing
# exactly five names: clang, clang++, clangd, dsymutil, lldb. Know the cost
# before relying on it. Homebrew clang++ defaults to gnu++17 where Apple
# clang++ defaults to gnu++14, so five ordinary pre-C++17 constructs build
# under /usr/bin/clang++ and fail here: register, dynamic exception specs,
# std::random_shuffle, auto_ptr, unary_function. Pin -std=gnu++14 when that
# bites. It masks in reverse too, since C++17 code builds here and then fails
# on a stock Mac.
#
# Note the asymmetry with gcc, which is intended and not an oversight: the gcc
# formula IS installed (see FORMULAE above) but is NOT put ahead of the system.
# The reason is NOT a macOS-specific Homebrew policy, which is the tempting
# wrong explanation - the formula configures with --program-suffix=-16
# (gcc.rb:81, in the shared args array outside the OS.mac? branch, so Linux
# gets the same names). The unversioned drivers are never built, so there is
# nothing to link. A bare gcc therefore stays the Apple clang driver, which is
# what Python C extensions, node-gyp and anything touching ObjC or the Apple
# frameworks assume. Exactly one driver is unversioned: gfortran, so plain
# gfortran already IS GCC 16. For GNU C or C++, name it - gcc-16, g++-16 - or
# set CC and CXX per project.
# NOTE: keep this comment free of apostrophes - the whole block is a
# single-quoted bash string and one apostrophe ends it.
export PATH="$BREW_PREFIX/opt/llvm/bin:$PATH"

# Flags for building against Homebrew LLVM, under LLVM_-prefixed names.
#
# These were once exported as bare LDFLAGS and CPPFLAGS, which meant every
# autotools configure, make implicit rule, setuptools C-extension build and
# node-gyp run in every login shell inherited the LLVM header and library
# search paths whether or not it wanted them. brew info llvm documents these
# as flags you opt into per build, and warns that llvm is keg-only precisely
# because a parallel toolchain causes trouble. The bare names were also a
# clobbering assignment, so nothing else could add to them.
#
# Opt in when you actually are building against LLVM:
#   LDFLAGS="$LLVM_LDFLAGS" CPPFLAGS="$LLVM_CPPFLAGS" ./configure
export LLVM_LDFLAGS="-L$BREW_PREFIX/opt/llvm/lib"
export LLVM_CPPFLAGS="-I$BREW_PREFIX/opt/llvm/include"

# Rust. Two directories, and both are needed.
#
# rustup is keg-only and its shims - rustc, cargo, rustfmt, clippy - live in
# the keg, which brew info rustup tells you to put on PATH. Until 2026-08-29
# only ~/.cargo/bin was added here, and on this machine that directory did not
# even exist, so rustc and cargo were absent from PATH entirely while rustup
# and a working stable toolchain were installed the whole time.
#
# ~/.cargo/bin stays as well, but for the other thing: it is where `cargo
# install <tool>` puts binaries, which the keg knows nothing about.
export PATH="$BREW_PREFIX/opt/rustup/bin:$PATH"
export PATH="$HOME/.cargo/bin:$PATH"

# Go
export GOPATH="$HOME/go"
export PATH="$GOPATH/bin:$PATH"

# MacTeX
if [[ -d "/Library/TeX/texbin" ]]; then
  export PATH="/Library/TeX/texbin:$PATH"
fi

# User-local binaries. Holds tools installed from a project release tarball
# rather than Homebrew, because no working formula exists for them - verible
# is the one this was added for; see the EXTRAS section of mac-setup.sh. It is
# prepended, so a tool here beats a Homebrew package of the same name. That is
# deliberate: nothing lands here unless Homebrew could not supply it.
# NOTE: keep this comment free of apostrophes - the whole block is a
# single-quoted bash string and one apostrophe ends it.
export PATH="$HOME/.local/bin:$PATH"

# .NET global tools, which is where dotnet puts anything installed with
# `dotnet tool install -g` - csharp-ls is the one this was added for. The SDK
# root is set too, because Homebrew installs dotnet into a keg the launcher
# does not look in by default. The opt path survives an upgrade; the Cellar
# path the wrapper script names would not.
if [[ -d "$HOME/.dotnet/tools" ]]; then
  export PATH="$HOME/.dotnet/tools:$PATH"
fi
if [[ -z "${DOTNET_ROOT:-}" && -d "$HOMEBREW_PREFIX/opt/dotnet/libexec" ]]; then
  export DOTNET_ROOT="$HOMEBREW_PREFIX/opt/dotnet/libexec"
fi'

inject_block "$ZSH_PATHS" "EDITOR-CONFIG" \
'# Default editor: Neovim, with the ACH-NEOVIM configuration in ~/.config/nvim
export EDITOR='\''nvim'\''
export VISUAL='\''nvim'\'''

inject_block "$ZSH_PATHS" "FZF-ENV" \
'# fzf: use ripgrep as default file finder if available
if command -v rg &>/dev/null; then
  export FZF_DEFAULT_COMMAND='\''rg --files --hidden --follow --glob "!.git/*"'\''
fi'

success "~/.zsh_paths configured"

# ═════════════════════════════════════════════════════════════════════
#  FILE 2: ~/.zsh_aliases - aliases and shell shortcuts
# ═════════════════════════════════════════════════════════════════════
info "Configuring ~/.zsh_aliases ..."

inject_block "$ZSH_ALIASES" "EZA-ALIASES" \
'# eza - modern ls replacement with icons and git status
# --icons=auto and --color=auto: icons and colour in a terminal window only, so
# a pipe or a file gets plain names with no escape codes in them.
if command -v eza &>/dev/null; then
  alias ls='\''eza --icons=auto --color=auto --group-directories-first'\''
  alias ll='\''eza -l --icons=auto --color=auto --group-directories-first --git --time-style=long-iso'\''
  alias la='\''eza -la --icons=auto --color=auto --group-directories-first --git --time-style=long-iso'\''
  alias lt='\''eza -l --sort=modified --icons=auto --color=auto --group-directories-first --git --time-style=long-iso'\''
  alias tree='\''eza --tree --icons=auto --color=auto --group-directories-first'\''
fi'

inject_block "$ZSH_ALIASES" "BAT-ALIASES" \
'# bat - cat with syntax highlighting
if command -v bat &>/dev/null; then
  alias cat='\''bat --paging=never'\''
  alias catp='\''bat'\''
fi'

inject_block "$ZSH_ALIASES" "FD-ALIASES" \
'# fd - fast find replacement
if command -v fd &>/dev/null; then
  alias find='\''fd'\''
fi'

inject_block "$ZSH_ALIASES" "GENERAL-ALIASES" \
'# General shortcuts
alias ..='\''cd ..'\''
alias ...='\''cd ../..'\''
alias ....='\''cd ../../..'\''
alias mkdir='\''mkdir -p'\''
alias df='\''df -h'\''
alias du='\''dust'\''
alias top='\''btm'\''
alias diff='\''difft'\''
alias ports='\''lsof -iTCP -sTCP:LISTEN -n -P'\''
alias myip='\''curl -s ifconfig.me'\''
alias reload='\''exec zsh'\'''

inject_block "$ZSH_ALIASES" "GIT-ALIASES" \
'# Git shortcuts (supplement oh-my-zsh git plugin)
alias gs='\''git status'\''
alias gd='\''git diff'\''
alias gds='\''git diff --staged'\''
alias glog='\''git log --oneline --graph --decorate -20'\'''

success "~/.zsh_aliases configured"

# ═════════════════════════════════════════════════════════════════════
#  FILE 3: ~/.zshrc - main shell config (sources paths & aliases)
# ═════════════════════════════════════════════════════════════════════
info "Configuring ~/.zshrc ..."

# P10k instant prompt MUST be the very first thing in .zshrc
inject_block_top "$ZSHRC" "P10K-INSTANT-PROMPT" \
'# Enable Powerlevel10k instant prompt. Should stay close to the top of ~/.zshrc.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi'

# Source paths file (must come early, before Oh My Zsh needs BREW_PREFIX)
inject_block "$ZSHRC" "SOURCE-PATHS" \
'# Load PATH exports and environment variables
[[ -f ~/.zsh_paths ]] && source ~/.zsh_paths'

# Oh My Zsh configuration
inject_block "$ZSHRC" "OH-MY-ZSH-CONFIG" \
'# Oh My Zsh
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="powerlevel10k/powerlevel10k"

# Plugins
plugins=(
  git
  zsh-autosuggestions
  zsh-syntax-highlighting
  zsh-completions
  fzf
)

# zsh-completions: add to fpath BEFORE compinit (sourced by oh-my-zsh)
fpath+=${ZSH_CUSTOM:-${ZSH:-~/.oh-my-zsh}/custom}/plugins/zsh-completions/src

source "$ZSH/oh-my-zsh.sh"'

# Source aliases file (after Oh My Zsh so aliases can override omz defaults)
inject_block "$ZSHRC" "SOURCE-ALIASES" \
'# Load aliases and shell shortcuts
[[ -f ~/.zsh_aliases ]] && source ~/.zsh_aliases'

# zoxide init (needs to run, not just be an alias)
inject_block "$ZSHRC" "ZOXIDE" \
'# zoxide - smarter cd command (use "z" to jump, "zi" for interactive)
if command -v zoxide &>/dev/null; then
  eval "$(zoxide init zsh)"
fi'

# fzf: the fzf plugin in OH-MY-ZSH-CONFIG loads the key bindings and the
# completion. FZF-SOURCE loaded them a second time, so it is taken out of any
# ~/.zshrc an earlier run wrote it into.
remove_block "$ZSHRC" "FZF-SOURCE"

# Shell history options
inject_block "$ZSHRC" "SHELL-OPTIONS" \
'# History
HISTSIZE=50000
SAVEHIST=50000
setopt HIST_IGNORE_ALL_DUPS
setopt HIST_SAVE_NO_DUPS
setopt SHARE_HISTORY'

# P10k config sourcing (should be near the bottom)
inject_block "$ZSHRC" "P10K-SOURCE" \
'# Powerlevel10k prompt settings, which mac-setup.sh installs when absent
[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh'

# ═════════════════════════════════════════════════════════════════════
#  FILES 4 & 5: ~/.zshenv and ~/.zprofile - make PATH apply to ALL shells
# ═════════════════════════════════════════════════════════════════════
# ~/.zshrc alone covers INTERACTIVE zsh only, so scripts, `zsh -c`, cron jobs
# and `ssh <host> <cmd>` used to get the system PATH while the terminal got
# the Homebrew one - same command, different compiler and different coreutils.
# Fixing that takes both files below, for two different reasons.
info "Configuring ~/.zshenv and ~/.zprofile ..."

inject_block "$ZSHENV" "SOURCE-PATHS" \
'# Load PATH exports and environment variables.
#
# zsh reads this file for EVERY shell - interactive or not, login or not - so
# this is what makes scripts, zsh -c, cron and ssh <host> <cmd> see the same
# PATH the terminal does. It is deliberately not the only place: for a LOGIN
# shell the macOS path_helper runs afterwards out of /etc/zprofile and rebuilds
# PATH with the system directories near the front, undoing these prepends. That
# is what the matching block in ~/.zprofile repairs.
# NOTE: this file is also read by scp and sftp sessions, so nothing here may
# ever write to stdout - any output corrupts those transfers.
[[ -f ~/.zsh_paths ]] && source ~/.zsh_paths'

inject_block "$ZPROFILE" "SOURCE-PATHS" \
'# Re-load PATH exports AFTER the macOS path_helper has run.
#
# /etc/zprofile runs /usr/libexec/path_helper for every login shell, which
# rebuilds PATH from /etc/paths and /etc/paths.d and puts /usr/bin near the
# front - undoing the prepends ~/.zshenv just made. zsh reads /etc/zprofile
# before ~/.zprofile, so re-sourcing here is what puts Homebrew LLVM, coreutils,
# curl and TeX back ahead of the system copies. Without it a non-interactive
# login shell (zsh -lc, ssh <host> <cmd>) silently gets the system clang and
# system coreutils while the terminal gets Homebrew.
#
# Re-sourcing is safe and cheap: typeset -U in the sourced file makes repeat
# prepends idempotent, and its Homebrew block is guarded on HOMEBREW_PREFIX so
# brew shellenv does not run a second time.
[[ -f ~/.zsh_paths ]] && source ~/.zsh_paths'

success "~/.zshenv and ~/.zprofile configured (PATH now applies to non-interactive shells)"

success "~/.zshrc configured (sources ~/.zsh_paths and ~/.zsh_aliases)"
info "File structure:"
echo "    ~/.zsh_paths   - PATH exports, env variables (edit paths here)"
echo "    ~/.zsh_aliases - aliases and shortcuts (edit aliases here)"
echo "    ~/.zshrc       - sources both + Oh My Zsh + plugins (interactive only)"
echo "    ~/.zshenv      - sources ~/.zsh_paths for EVERY shell (scripts, zsh -c, cron)"
echo "    ~/.zprofile    - re-sources it after the macOS path_helper reorders PATH"

fi  # end DRY_RUN guard around dotfile writes

fi  # end SKIP_SHELL

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: NEOVIM CONFIGURATION
# ─────────────────────────────────────────────────────────────────────
# ACH-NEOVIM is the Neovim configuration, and its repository also holds the
# settings for Ghostty, the terminal it runs in. Both steps leave an existing
# ~/.config/nvim or ~/.config/ghostty/config.ghostty exactly as they find it.
section "Post-Install: Neovim Configuration"

NVIM_CONFIG="$HOME/.config/nvim"
NVIM_REPO="https://github.com/anirbanchakraborty-dev/ACH-NEOVIM"
GHOSTTY_CONFIG="$HOME/.config/ghostty/config.ghostty"
GHOSTTY_SOURCE="$NVIM_CONFIG/ghostty/config.ghostty"
if $SKIP_EDITOR; then
    warn "Skipping the Neovim configuration and Ghostty settings (--skip-editor)"
else
    if [ -e "$NVIM_CONFIG" ] || [ -L "$NVIM_CONFIG" ]; then
        success "~/.config/nvim already present - left as it is"
    elif $DRY_RUN; then
        info "[DRY RUN] Would git clone $NVIM_REPO -> $NVIM_CONFIG"
    else
        info "Cloning ACH-NEOVIM..."
        mkdir -p "$HOME/.config"
        if git clone "$NVIM_REPO" "$NVIM_CONFIG"; then
            success "ACH-NEOVIM cloned to ~/.config/nvim"
        else
            warn "Failed to clone $NVIM_REPO"
            FAILED_ITEMS+=("ACH-NEOVIM (git clone)")
        fi
    fi

    if [ -e "$GHOSTTY_CONFIG" ] || [ -L "$GHOSTTY_CONFIG" ]; then
        success "~/.config/ghostty/config.ghostty already present - left as it is"
    elif $DRY_RUN; then
        info "[DRY RUN] Would link $GHOSTTY_CONFIG -> $GHOSTTY_SOURCE"
    elif [ -f "$GHOSTTY_SOURCE" ]; then
        mkdir -p "$(dirname "$GHOSTTY_CONFIG")"
        ln -s "$GHOSTTY_SOURCE" "$GHOSTTY_CONFIG"
        success "Linked ~/.config/ghostty/config.ghostty to the copy in ~/.config/nvim"
    else
        warn "$GHOSTTY_SOURCE not found - Ghostty keeps its default settings"
        FAILED_ITEMS+=("Ghostty settings ($GHOSTTY_SOURCE missing)")
    fi
fi

# ─────────────────────────────────────────────────────────────────────
# POST-INSTALL: macOS SYSTEM DEFAULTS
# ─────────────────────────────────────────────────────────────────────
if $SKIP_MACOS; then
    section "macOS System Defaults"
    warn "Skipping macOS defaults (--skip-macos)"
else
    section "macOS System Defaults"
    info "Preventing .DS_Store on network and USB volumes..."

    if ! $DRY_RUN; then
        defaults write com.apple.desktopservices DSDontWriteNetworkStores -bool true   # No .DS_Store on network volumes
        defaults write com.apple.desktopservices DSDontWriteUSBStores -bool true       # No .DS_Store on USB
        success ".DS_Store defaults applied"
    else
        info "[DRY RUN] Would apply .DS_Store defaults"
    fi
fi

# ─────────────────────────────────────────────────────────────────────
# CLEANUP
# ─────────────────────────────────────────────────────────────────────
section "Cleanup & Brewfile Export"

if ! $DRY_RUN; then
    brew cleanup
    success "Homebrew cache cleaned"

    # Export a Brewfile snapshot for easy replication
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    BREWFILE="$SCRIPT_DIR/Brewfile"
    brew bundle dump --file="$BREWFILE" --force 2>/dev/null && \
        success "Brewfile exported to $BREWFILE" || \
        warn "Could not export Brewfile (brew bundle may not be available)"
else
    info "[DRY RUN] Would clean Homebrew cache and export Brewfile"
fi

# Mark the script as having reached its natural end. The EXIT trap
# (registered near the top) prints the final summary + manual steps
# whether we get here normally or exit early via Ctrl-C / error.
SCRIPT_COMPLETED=true