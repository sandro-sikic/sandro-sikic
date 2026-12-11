#!/usr/bin/env bash
set -euo pipefail

# Migrates Docker Compose projects from this host to another host over SSH:
# project directories, bind-mounted data, named volumes and local-only images
# are copied to the same paths/names on the target, then the projects are
# started there. Run it on the SOURCE host.
#
# With --dir it instead moves plain directories: each one is packed into a
# compressed tar archive, sent with rsync and unpacked on the target.

SSH_PORT=""
SSH_IDENTITY=""
DRY_RUN=false
ASSUME_YES=false
OVERWRITE=false
ALL_IMAGES=false
NO_START=false
RESTART_SOURCE=false
XATTRS=false
TARGET=""
SELECTED_PROJECTS=()
DIRS=()
DEST=""

usage() {
    cat <<EOF
Usage: sudo $0 [options] <user@target-host> [project...]
       sudo $0 [options] --dir PATH [--dir PATH...] <user@target-host>

Migrates Docker Compose projects from this host to <user@target-host>.
Without project names, every compose project on this host is migrated.

For each project it:
  1. stops the project's running containers on this host
  2. copies the project directory and compose files to the same path
  3. copies bind-mounted host paths to the same paths
  4. recreates named volumes (with their labels) and copies their data
  5. transfers images that exist only locally (not pulled from a registry)
  6. runs 'docker compose up -d' on the target

When no project names are given, every other local volume is copied too
(data and labels): volumes whose containers were removed, volumes of
skipped projects and volumes of containers outside compose. No containers
are recreated for those. A non-compose container using such a volume is
stopped while it is copied and started again afterwards.

Projects are migrated one at a time and everything that can be migrated
is. A project that cannot be (its directory or compose file is gone, it
already exists on the target, a copy step fails, ...) is skipped — and if
it was already stopped, started again here — and the run carries on. The
summary at the end lists what was migrated, what was not and why, and the
parts that were deliberately not copied. Exit status is 1 if anything
could not be migrated.

Source containers of migrated projects are left stopped so the same
services never run on both hosts.

Directory mode (--dir): no Docker involved. Each directory is packed into a
compressed tar archive (zstd if both hosts have it, gzip otherwise) with
permissions and numeric ownership preserved, sent with rsync (resumable),
unpacked into a staging directory on the target and then moved into place
at the same path (or --dest). Nothing on this host is stopped or removed.

Options:
  -p, --port PORT        SSH port of the target
  -i, --identity FILE    SSH private key to use
  -n, --dry-run          print the migration plan, change nothing
  -y, --yes              do not ask for confirmation
      --overwrite        allow copying over paths/volumes that already exist
                         on the target (mirrors them with rsync --delete)
      --all-images       transfer every image instead of letting the target
                         pull registry images
      --no-start         copy everything but do not start the projects on
                         the target
      --restart-source   start the source containers again afterwards
      --xattrs           also copy extended attributes (off by default: on an
                         SELinux target, e.g. Flatcar or Fedora, rsync would
                         try to strip the target's SELinux labels and fail)
  -d, --dir PATH         directory mode: migrate PATH instead of compose
                         projects (repeatable)
      --dest PATH        directory mode: put the directory at PATH on the
                         target instead of the same path (one --dir only)
  -h, --help             show this help

Requirements:
  this host:   root, docker, rsync, ssh
  target host: docker with the compose plugin, rsync; the SSH user must be
               root or have passwordless sudo
  --dir mode:  GNU tar, rsync and ssh on both hosts (no docker needed);
               zstd optional. The archive is staged in \$TMPDIR (default
               /var/tmp) here and next to the destination on the target,
               so both need free space for it.
EOF
}

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
warn() { printf 'Warning: %s\n' "$*" >&2; }
info() { printf '\n==> %s\n' "$*"; }

ORIGINAL_ARGS=("$@")   # the parser below shifts them away; needed for sudo re-exec

while [[ $# -gt 0 ]]; do
    case $1 in
        -p|--port) [[ $# -ge 2 ]] || die "$1 needs a value"; SSH_PORT=$2; shift ;;
        -i|--identity) [[ $# -ge 2 ]] || die "$1 needs a value"; SSH_IDENTITY=$2; shift ;;
        -n|--dry-run) DRY_RUN=true ;;
        -y|--yes) ASSUME_YES=true ;;
        --overwrite) OVERWRITE=true ;;
        --all-images) ALL_IMAGES=true ;;
        --no-start) NO_START=true ;;
        --restart-source) RESTART_SOURCE=true ;;
        --xattrs) XATTRS=true ;;
        -d|--dir) [[ $# -ge 2 ]] || die "$1 needs a value"; DIRS+=("$2"); shift ;;
        --dest) [[ $# -ge 2 ]] || die "$1 needs a value"; DEST=$2; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) printf 'Error: unknown option: %s\n' "$1" >&2; usage >&2; exit 1 ;;
        *)
            if [[ -z $TARGET ]]; then TARGET=$1; else SELECTED_PROJECTS+=("$1"); fi
            ;;
    esac
    shift
done

[[ -n $TARGET ]] || { usage >&2; exit 1; }

DIR_MODE=false
if [[ ${#DIRS[@]} -gt 0 ]]; then
    DIR_MODE=true
    [[ ${#SELECTED_PROJECTS[@]} -eq 0 ]] || die "project names cannot be combined with --dir"
    [[ -z $DEST || ${#DIRS[@]} -eq 1 ]] || die "--dest works with a single --dir only"
    [[ -z $DEST || $DEST == /* ]] || die "--dest must be an absolute path"
elif [[ -n $DEST ]]; then
    die "--dest only works together with --dir"
fi

# Reading volume data and root-owned bind mounts needs root. Keep the SSH
# agent so the calling user's keys still work after sudo.
if [[ $EUID -ne 0 ]]; then
    exec sudo --preserve-env=SSH_AUTH_SOCK -- "$0" "${ORIGINAL_ARGS[@]}"
fi

# A plain 'sudo ./dockerMigration.sh' (or 'sudo -i' first) wipes SSH_AUTH_SOCK,
# which breaks SSH agent forwarding. Recover it from the nearest ancestor
# process that still has it (the user's login shell).
recover_ssh_agent() {
    [[ -n ${SSH_AUTH_SOCK:-} && -S $SSH_AUTH_SOCK ]] && return 0
    local pid=$$ sock
    while [[ $pid -gt 1 ]]; do
        pid=$(awk '/^PPid:/ {print $2}' "/proc/$pid/status" 2>/dev/null) || return 0
        [[ -n $pid && $pid -gt 0 && -r /proc/$pid/environ ]] || return 0
        sock=$(tr '\0' '\n' 2>/dev/null <"/proc/$pid/environ" | sed -n 's/^SSH_AUTH_SOCK=//p' | head -n1) || sock=""
        if [[ -n $sock && -S $sock ]]; then
            export SSH_AUTH_SOCK=$sock
            echo "Using the SSH agent of your login session ($sock)"
            return 0
        fi
    done
}
recover_ssh_agent

if $DIR_MODE; then LOCAL_DEPS=(tar rsync ssh); else LOCAL_DEPS=(docker rsync ssh); fi
for dep in "${LOCAL_DEPS[@]}"; do
    command -v "$dep" >/dev/null 2>&1 || die "'$dep' was not found in PATH"
done
if $DIR_MODE; then
    tar --version 2>/dev/null | grep -q 'GNU tar' || die "GNU tar is required on this host"
else
    docker info >/dev/null 2>&1 || die "cannot talk to the local Docker daemon"
fi

# ---------------------------------------------------------------------------
# SSH: one multiplexed connection, opened as the invoking user so their keys,
# config and known_hosts are used; every later ssh/rsync call (run as root)
# reuses it.
# ---------------------------------------------------------------------------

CTL_DIR=$(mktemp -d /tmp/dockerMigration.XXXXXX)
CTL_SOCK="$CTL_DIR/mux"
INVOKER=${SUDO_USER:-root}
[[ $INVOKER != root ]] && chown "$INVOKER" "$CTL_DIR"

SSH_OPTS=(-o ControlPath="$CTL_SOCK" -o ControlMaster=no -o BatchMode=yes)
[[ -n $SSH_PORT ]] && SSH_OPTS+=(-p "$SSH_PORT")

MASTER_OPTS=(-M -N -f -o ControlPath="$CTL_SOCK" -o ControlPersist=yes)
[[ -n $SSH_PORT ]] && MASTER_OPTS+=(-p "$SSH_PORT")
[[ -n $SSH_IDENTITY ]] && MASTER_OPTS+=(-i "$SSH_IDENTITY")

STOPPED_CONTAINERS=()   # containers of the project being migrated right now
LOCAL_TEMP=()       # local archives to delete on exit
REMOTE_TEMP=()      # remote archives/staging dirs to delete on exit

cleanup() {
    local status=$?
    if [[ ${#STOPPED_CONTAINERS[@]} -gt 0 ]]; then
        warn "migration was interrupted — starting the stopped source containers again"
        docker start "${STOPPED_CONTAINERS[@]}" >/dev/null || \
            warn "could not restart: ${STOPPED_CONTAINERS[*]}"
    fi
    [[ ${#LOCAL_TEMP[@]} -gt 0 ]] && rm -rf "${LOCAL_TEMP[@]}"
    if [[ ${#REMOTE_TEMP[@]} -gt 0 ]]; then
        remote rm -rf "${REMOTE_TEMP[@]}" >/dev/null 2>&1 || \
            warn "could not remove leftovers on $TARGET: ${REMOTE_TEMP[*]}"
    fi
    ssh "${SSH_OPTS[@]}" -O exit "$TARGET" >/dev/null 2>&1 || true
    rm -rf "$CTL_DIR"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

ssh_failed() {
    printf 'Error: SSH connection to %s as local user %s failed.\n' "$TARGET" "$INVOKER" >&2
    if [[ -n ${SSH_AUTH_SOCK:-} ]]; then
        printf '  SSH agent in use: %s\n' "$SSH_AUTH_SOCK" >&2
    else
        printf '  No SSH agent found. With agent forwarding, check that "ssh-add -l" lists\n' >&2
        printf '  your key in this session, and run the script without sudo (it elevates\n' >&2
        printf '  itself and keeps the agent).\n' >&2
    fi
    printf '  Test the login directly with: ssh %s true\n' "$TARGET" >&2
    exit 1
}

info "Connecting to $TARGET"
if [[ $INVOKER != root ]]; then
    sudo -u "$INVOKER" env ${SSH_AUTH_SOCK:+SSH_AUTH_SOCK="$SSH_AUTH_SOCK"} \
        ssh "${MASTER_OPTS[@]}" "$TARGET" || ssh_failed
else
    ssh "${MASTER_OPTS[@]}" "$TARGET" || ssh_failed
fi

# Quote arguments into one string for the remote shell.
quote() { local out; printf -v out '%q ' "$@"; printf '%s' "${out% }"; }

REMOTE_SUDO=""
if [[ $(ssh -n "${SSH_OPTS[@]}" "$TARGET" 'id -u') != 0 ]]; then
    ssh -n "${SSH_OPTS[@]}" "$TARGET" 'sudo -n true' >/dev/null 2>&1 || \
        die "the SSH user on $TARGET is not root and has no passwordless sudo"
    REMOTE_SUDO="sudo -n"
fi

# Run a command on the target as root.
remote() { ssh -n "${SSH_OPTS[@]}" "$TARGET" "$REMOTE_SUDO $(quote "$@")"; }

remote sh -c "command -v rsync" >/dev/null 2>&1 || die "'rsync' was not found on $TARGET"
if $DIR_MODE; then
    remote tar --version 2>/dev/null | grep -q 'GNU tar' || die "GNU tar is required on $TARGET"
else
    remote sh -c "command -v docker" >/dev/null 2>&1 || die "'docker' was not found on $TARGET"
    remote docker compose version >/dev/null 2>&1 || die "'docker compose' does not work on $TARGET"
fi

RSYNC=(rsync -aH --numeric-ids --delete --info=progress2
       -e "ssh $(quote "${SSH_OPTS[@]}")")
[[ -n $REMOTE_SUDO ]] && RSYNC+=(--rsync-path="sudo -n rsync")

# Copy ACLs (-A) only when both rsync builds support them: a build without
# ACL support rejects every transfer using -A. Extended attributes (-X) only
# with --xattrs: they include security.selinux, and on an SELinux target
# rsync then tries to remove the target's labels, which the kernel refuses.
# 'rsync --version' lists each capability, or "no <capability>" when absent.
LOCAL_RSYNC_CAPS=$(rsync --version 2>/dev/null || true)
REMOTE_RSYNC_CAPS=$(remote rsync --version 2>/dev/null || true)
rsync_supports() {   # <capability>, e.g. ACLs or xattrs
    local caps
    for caps in "$LOCAL_RSYNC_CAPS" "$REMOTE_RSYNC_CAPS"; do
        grep -qiw "no $1" <<<"$caps" && return 1
        grep -qiw "$1" <<<"$caps" || return 1
    done
}
if rsync_supports ACLs; then RSYNC+=(-A); else warn "rsync on one of the hosts has no ACL support — ACLs are not copied (ownership and permissions still are)"; fi
if $XATTRS; then
    if rsync_supports xattrs; then RSYNC+=(-X); else warn "rsync on one of the hosts has no xattr support — --xattrs ignored"; fi
fi

# Test copy with the exact settings before anything is stopped: a problem
# here (rsync options, permissions, sudo) would make every item fail.
PROBE=$(mktemp -d)
echo probe >"$PROBE/probe"
REMOTE_PROBE=$(remote mktemp -d) || die "cannot create a temporary directory on $TARGET"
if ! "${RSYNC[@]}" --info=none "$PROBE/" "$TARGET:$REMOTE_PROBE/"; then
    rm -rf "$PROBE"; remote rm -rf "$REMOTE_PROBE" >/dev/null 2>&1 || true
    die "test copy to $TARGET failed (see above) — nothing was stopped or changed"
fi
rm -rf "$PROBE"; remote rm -rf "$REMOTE_PROBE" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Bookkeeping and summary: migrate everything possible, report the rest.
# ---------------------------------------------------------------------------

MIGRATED=()     # what made it to the target
FAILED=()       # projects/directories that could not be migrated, with reason
NOT_COPIED=()   # parts deliberately left behind (system paths, anon volumes, ...)
LEFT_STOPPED=() # source containers stopped after a successful migration
FAIL_STEP=""    # step currently running, used in failure reasons

failed() { FAILED+=("$1 — $2"); }

summary() {
    info "Summary"
    if [[ ${#MIGRATED[@]} -gt 0 ]]; then
        echo "Migrated (${#MIGRATED[@]}):"
        printf '  %s\n' "${MIGRATED[@]}"
    else
        echo "Migrated: nothing"
    fi
    if [[ ${#FAILED[@]} -gt 0 ]]; then
        echo "Could NOT migrate (${#FAILED[@]}):"
        printf '  %s\n' "${FAILED[@]}"
    fi
    if [[ ${#NOT_COPIED[@]} -gt 0 ]]; then
        echo "Not copied — copy/recreate these yourself if you need them:"
        printf '%s\n' "${NOT_COPIED[@]}" | awk '!seen[$0]++' | sed 's/^/  /'
    fi
    if [[ ${#LEFT_STOPPED[@]} -gt 0 ]]; then
        echo "Source containers of migrated projects are stopped. Once $TARGET works,"
        echo "remove them with 'docker compose down' in each project directory, or"
        echo "start them again with:"
        echo "  docker start ${LEFT_STOPPED[*]}"
    fi
    [[ ${#FAILED[@]} -eq 0 ]]
}

confirm() {
    $ASSUME_YES && return 0
    local answer
    printf '\n%s [y/N] ' "$1"
    read -r answer </dev/tty || answer=""
    [[ $answer == [yY] || $answer == [yY][eE][sS] ]]
}

# Remove this item's temporary files on both hosts (used after each item).
drop_temp() {
    [[ ${#LOCAL_TEMP[@]} -gt 0 ]] && rm -rf "${LOCAL_TEMP[@]}"
    [[ ${#REMOTE_TEMP[@]} -gt 0 ]] && { remote rm -rf "${REMOTE_TEMP[@]}" >/dev/null 2>&1 || true; }
    LOCAL_TEMP=(); REMOTE_TEMP=()
}

# ---------------------------------------------------------------------------
# Directory mode
# ---------------------------------------------------------------------------

migrate_one_dir() {   # <src> <dst> <index>
    local src=$1 dst=$2 tag="dockerMigration.$$.$3"
    local archive parent rarchive rstage

    FAIL_STEP="packing"; info "Packing $src"
    archive=$(mktemp "${TMPDIR:-/var/tmp}/$tag.XXXXXX.tar.$EXT") || return 1
    LOCAL_TEMP+=("$archive")
    tar -C "$(dirname "$src")" --numeric-owner -cpf - "$(basename "$src")" | "${COMPRESS[@]}" >"$archive" || return 1
    echo "Archive: $(du -h "$archive" | cut -f1)"

    FAIL_STEP="sending"; info "Sending to $TARGET:$dst"
    parent=$(dirname "$dst")
    rarchive="$parent/.$tag.tar.$EXT"
    rstage="$parent/.$tag.stage"
    remote mkdir -p "$parent" || return 1
    REMOTE_TEMP+=("$rarchive" "$rstage")
    "${SEND[@]}" "$archive" "$TARGET:$rarchive" || return 1

    FAIL_STEP="unpacking on $TARGET"; info "Unpacking on $TARGET"
    # Kept on one line: a multi-line script would be quoted as $'...',
    # which a plain sh login shell on the target cannot parse.
    # shellcheck disable=SC2016  # expanded by the remote shell
    remote sh -c 'set -e; archive=$1 stage=$2 dst=$3 name=$4 decompress=$5;'\
' rm -rf "$stage"; mkdir "$stage";'\
' $decompress "$archive" | tar -C "$stage" --numeric-owner -xpf -;'\
' rm -f "$archive"; rm -rf "$dst"; mv "$stage/$name" "$dst"; rmdir "$stage"' \
        sh "$rarchive" "$rstage" "$dst" "$(basename "$src")" "$DECOMPRESS" || return 1
}

migrate_dirs() {
    if command -v zstd >/dev/null 2>&1 && remote sh -c "command -v zstd" >/dev/null 2>&1; then
        COMPRESS=(zstd -T0 -q -c); DECOMPRESS="zstd -dc"; EXT=zst
    else
        COMPRESS=(gzip -c); DECOMPRESS="gzip -dc"; EXT=gz
    fi
    SEND=(rsync --partial --info=progress2 -e "ssh $(quote "${SSH_OPTS[@]}")")
    [[ -n $REMOTE_SUDO ]] && SEND+=(--rsync-path="sudo -n rsync")

    local -a srcs=() dsts=() notes=()
    local d src dst i
    for d in "${DIRS[@]}"; do
        if [[ ! -d $d ]]; then failed "$d" "not a directory on this host"; continue; fi
        src=$(cd "$d" && pwd -P)
        if [[ $src == / ]]; then failed "/" "refusing to migrate the root directory"; continue; fi
        dst=${DEST:-$src}; dst=${dst%/}
        if remote test -e "$dst"; then
            if ! $OVERWRITE; then failed "$src" "$dst already exists on $TARGET (use --overwrite to replace it)"; continue; fi
            notes+=("$dst")
        fi
        srcs+=("$src"); dsts+=("$dst")
    done

    info "Directory migration plan: $HOSTNAME -> $TARGET (compression: $EXT)"
    for i in "${!srcs[@]}"; do
        printf '  %-8s %s -> %s\n' "$(du -sh "${srcs[$i]}" 2>/dev/null | cut -f1)" "${srcs[$i]}" "${dsts[$i]}"
    done
    [[ ${#srcs[@]} -gt 0 ]] || echo "  (nothing that can be migrated)"
    if [[ ${#notes[@]} -gt 0 ]]; then
        echo "Will be replaced on $TARGET (--overwrite):"
        printf '  %s\n' "${notes[@]}"
    fi
    if [[ ${#FAILED[@]} -gt 0 ]]; then
        echo "Will be skipped:"
        printf '  %s\n' "${FAILED[@]}"
    fi

    if $DRY_RUN; then echo; echo "Dry run — nothing was changed."; exit 0; fi
    [[ ${#srcs[@]} -gt 0 ]] || { summary; exit 1; }
    confirm "Migrate these directories to $TARGET?" || { echo "Canceled"; exit 0; }

    for i in "${!srcs[@]}"; do
        if migrate_one_dir "${srcs[$i]}" "${dsts[$i]}" "$i"; then
            MIGRATED+=("${srcs[$i]} -> $TARGET:${dsts[$i]}")
            echo "Done: ${srcs[$i]} -> $TARGET:${dsts[$i]}"
        else
            failed "${srcs[$i]}" "$FAIL_STEP failed (see the output above)"
            warn "${srcs[$i]}: $FAIL_STEP failed — continuing with the rest"
        fi
        drop_temp
    done
}

if $DIR_MODE; then
    migrate_dirs
    summary && exit 0 || exit 1
fi

# ---------------------------------------------------------------------------
# Discovery: build a plan per project, or record why it cannot be migrated.
# ---------------------------------------------------------------------------

info "Collecting compose projects"

mapfile -t ALL_PROJECTS < <(docker ps -a --format '{{.Label "com.docker.compose.project"}}' | sed '/^$/d' | sort -u)

CANDIDATES=()
if [[ ${#SELECTED_PROJECTS[@]} -gt 0 ]]; then
    for p in "${SELECTED_PROJECTS[@]}"; do
        if printf '%s\n' "${ALL_PROJECTS[@]}" | grep -qxF -- "$p"; then
            CANDIDATES+=("$p")
        else
            failed "$p" "no compose project with this name on this host"
        fi
    done
else
    CANDIDATES=("${ALL_PROJECTS[@]}")
fi

# When everything is migrated, volumes of these containers are copied too
# (see "Other volumes" below), but the containers themselves are not.
if [[ ${#SELECTED_PROJECTS[@]} -eq 0 ]]; then VOLS_NOTE=" (its volumes are copied)"; else VOLS_NOTE=""; fi
while IFS='|' read -r name project service; do
    [[ -n $name && -z $project ]] || continue
    if [[ -n $service ]]; then
        NOT_COPIED+=("container $name — task of swarm service $service; swarm services are not recreated$VOLS_NOTE")
    else
        NOT_COPIED+=("container $name — not managed by docker compose; recreate it on the target yourself$VOLS_NOTE")
    fi
done < <(docker ps -a --format '{{.Names}}|{{.Label "com.docker.compose.project"}}|{{.Label "com.docker.swarm.service.name"}}')

# Host paths that are never copied: system locations and runtime files.
is_system_path() {
    case $1 in
        /|/bin|/boot|/home|/lib|/lib32|/lib64|/media|/mnt|/opt|/root|/sbin|/srv|/var|/var/lib) return 0 ;;
        /etc|/etc/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*|/var/run|/var/run/*) return 0 ;;
        /tmp|/tmp/*|/usr|/usr/*|/boot/*|/var/log|/var/log/*|/var/lib/docker|/var/lib/docker/*) return 0 ;;
    esac
    return 1
}

# Print unique lines, dropping paths nested under another listed path.
outermost_paths() {
    local path kept covered
    local -a out=()
    while IFS= read -r path; do
        [[ -n $path ]] || continue
        covered=false
        for kept in "${out[@]}"; do
            [[ $path == "$kept" || $path == "$kept"/* ]] && { covered=true; break; }
        done
        $covered || out+=("$path")
    done < <(printf '%s\n' "$@" | sort -u)
    [[ ${#out[@]} -gt 0 ]] && printf '%s\n' "${out[@]}"
    return 0
}

declare -A P_DIR=() P_FILES=() P_PATHS=() P_VOLUMES=() P_IMAGES=() P_RUNNING=() P_REPLACE=()
PROJECTS=()

# Sets P_* for project $1 and returns 0, or returns 1 with SKIP_REASON set.
plan_project() {
    local p=$1 first wd files f id type name src image digests
    local -a ids cfgs resolved paths=() volumes=() images=() replace=() running

    mapfile -t ids < <(docker ps -aq --filter "label=com.docker.compose.project=$p")
    first=${ids[0]}
    wd=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$first")
    files=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$first")

    if [[ -z $wd ]]; then SKIP_REASON="its containers do not record a project directory"; return 1; fi
    if [[ ! -d $wd ]]; then SKIP_REASON="project directory $wd no longer exists on this host"; return 1; fi
    paths+=("$wd")

    # Older compose versions (docker-compose v1) store the compose file paths
    # relative to the working directory; make them absolute.
    IFS=',' read -ra cfgs <<<"$files"
    resolved=()
    for f in "${cfgs[@]}"; do
        [[ $f == /* ]] || f="$wd/$f"
        if [[ ! -f $f ]]; then SKIP_REASON="compose file $f no longer exists on this host"; return 1; fi
        resolved+=("$f"); paths+=("$f")
    done
    [[ ${#resolved[@]} -gt 0 ]] || { SKIP_REASON="its containers do not record a compose file"; return 1; }

    for id in "${ids[@]}"; do
        while IFS='|' read -r type name src; do
            case $type in
                bind)
                    if is_system_path "$src"; then
                        NOT_COPIED+=("bind $src — system path (project $p)")
                    elif [[ -d $src || -f $src ]]; then
                        paths+=("$src")
                    else
                        NOT_COPIED+=("bind $src — missing, or not a regular file/directory (project $p)")
                    fi
                    ;;
                volume)
                    if [[ $name =~ ^[0-9a-f]{64}$ ]]; then
                        NOT_COPIED+=("volume ${name:0:12}… — anonymous, recreated empty on the target (project $p)")
                    elif [[ $(docker volume inspect -f '{{.Driver}}|{{len .Options}}' "$name") != "local|0" ]]; then
                        NOT_COPIED+=("volume $name — non-local driver or driver options (project $p)")
                    else
                        volumes+=("$name")
                    fi
                    ;;
            esac
        done < <(docker inspect -f '{{range .Mounts}}{{.Type}}|{{.Name}}|{{.Source}}{{"\n"}}{{end}}' "$id")

        image=$(docker inspect -f '{{.Config.Image}}' "$id")
        if digests=$(docker image inspect -f '{{len .RepoDigests}}' "$image" 2>/dev/null); then
            if $ALL_IMAGES || [[ $digests == 0 ]]; then images+=("$image"); fi
        else
            NOT_COPIED+=("image $image — not present on this host, the target must pull or build it (project $p)")
        fi
    done

    mapfile -t paths < <(outermost_paths "${paths[@]}")
    mapfile -t volumes < <([[ ${#volumes[@]} -gt 0 ]] && printf '%s\n' "${volumes[@]}" | sort -u)
    mapfile -t images < <([[ ${#images[@]} -gt 0 ]] && printf '%s\n' "${images[@]}" | sort -u)

    local conflicts=()
    for f in "${paths[@]}"; do remote test -e "$f" && conflicts+=("$f"); done
    for f in "${volumes[@]}"; do remote docker volume inspect "$f" >/dev/null 2>&1 && conflicts+=("volume $f"); done
    if [[ ${#conflicts[@]} -gt 0 ]]; then
        if ! $OVERWRITE; then
            SKIP_REASON="already on $TARGET: ${conflicts[*]} (use --overwrite to replace)"
            return 1
        fi
        replace=("${conflicts[@]}")
    fi

    mapfile -t running < <(docker ps -q --filter "label=com.docker.compose.project=$p")

    P_DIR[$p]=$wd
    P_FILES[$p]=$(printf '%s\n' "${resolved[@]}")
    P_PATHS[$p]=$(printf '%s\n' "${paths[@]}")
    P_VOLUMES[$p]=$([[ ${#volumes[@]} -gt 0 ]] && printf '%s\n' "${volumes[@]}")
    P_IMAGES[$p]=$([[ ${#images[@]} -gt 0 ]] && printf '%s\n' "${images[@]}")
    P_RUNNING[$p]=$([[ ${#running[@]} -gt 0 ]] && printf '%s\n' "${running[@]}")
    P_REPLACE[$p]=$([[ ${#replace[@]} -gt 0 ]] && printf '%s\n' "${replace[@]}")
    return 0
}

for p in "${CANDIDATES[@]}"; do
    SKIP_REASON=""
    if plan_project "$p"; then PROJECTS+=("$p"); else failed "$p" "$SKIP_REASON"; fi
done

lines() { [[ -n $1 ]] && printf '%s\n' "$1"; return 0; }   # newline list -> lines

# Every other local volume: orphaned volumes (their containers were removed),
# volumes of skipped projects and of containers outside compose. Their data
# is copied; no containers are recreated for them. Only when migrating
# everything — naming projects restricts the run to those projects.
EXTRA_VOLUMES=()
declare -A V_USERS=()
if [[ ${#SELECTED_PROJECTS[@]} -eq 0 ]]; then
    declare -A handled=()
    for p in "${PROJECTS[@]}"; do
        while IFS= read -r vol; do handled[$vol]=1; done < <(lines "${P_VOLUMES[$p]}")
    done
    anonymous=0
    while IFS= read -r vol; do
        [[ -n $vol && -z ${handled[$vol]:-} ]] || continue
        if [[ $vol =~ ^[0-9a-f]{64}$ ]]; then anonymous=$((anonymous + 1)); continue; fi
        if [[ $(docker volume inspect -f '{{.Driver}}|{{len .Options}}' "$vol") != "local|0" ]]; then
            NOT_COPIED+=("volume $vol — non-local driver or driver options")
            continue
        fi
        if ! $OVERWRITE && remote docker volume inspect "$vol" >/dev/null 2>&1; then
            failed "volume $vol" "already on $TARGET (use --overwrite to replace)"
            continue
        fi
        EXTRA_VOLUMES+=("$vol")
        V_USERS[$vol]=$(docker ps -a --filter "volume=$vol" --format '{{.Names}}' | paste -sd, -)
    done < <(docker volume ls -q)
    [[ $anonymous -gt 0 ]] && NOT_COPIED+=("$anonymous anonymous volume(s) outside migrated projects — usually leftovers")
fi

# ---------------------------------------------------------------------------
# Plan
# ---------------------------------------------------------------------------

info "Migration plan: $HOSTNAME -> $TARGET"
for p in "${PROJECTS[@]}"; do
    mapfile -t running < <(lines "${P_RUNNING[$p]}")
    printf '%s  (%s, %d running container(s))\n' "$p" "${P_DIR[$p]}" "${#running[@]}"
    while IFS= read -r path; do
        printf '  path    %-8s %s\n' "$(du -sh "$path" 2>/dev/null | cut -f1)" "$path"
    done < <(lines "${P_PATHS[$p]}")
    while IFS= read -r vol; do
        printf '  volume  %-8s %s\n' "$(du -sh "$(docker volume inspect -f '{{.Mountpoint}}' "$vol")" 2>/dev/null | cut -f1)" "$vol"
    done < <(lines "${P_VOLUMES[$p]}")
    while IFS= read -r img; do printf '  image   %-8s %s\n' "" "$img"; done < <(lines "${P_IMAGES[$p]}")
    while IFS= read -r r; do printf '  replaces on target: %s\n' "$r"; done < <(lines "${P_REPLACE[$p]}")
done
if [[ ${#EXTRA_VOLUMES[@]} -gt 0 ]]; then
    echo "Other volumes — data only, no containers are recreated for them (${#EXTRA_VOLUMES[@]}):"
    for vol in "${EXTRA_VOLUMES[@]}"; do
        users=${V_USERS[$vol]:-}
        if [[ -n $users ]]; then users="used by: ${users//,/, }"; else users="not used by any container"; fi
        printf '  volume  %-8s %s  (%s)\n' \
            "$(du -sh "$(docker volume inspect -f '{{.Mountpoint}}' "$vol")" 2>/dev/null | cut -f1)" "$vol" "$users"
    done
fi
[[ ${#PROJECTS[@]} -gt 0 || ${#EXTRA_VOLUMES[@]} -gt 0 ]] || echo "(nothing can be migrated)"
if [[ ${#FAILED[@]} -gt 0 ]]; then
    echo "Will be skipped:"
    printf '  %s\n' "${FAILED[@]}"
fi
if [[ ${#NOT_COPIED[@]} -gt 0 ]]; then
    echo "Will not be copied:"
    printf '%s\n' "${NOT_COPIED[@]}" | awk '!seen[$0]++' | sed 's/^/  /'
fi

if $DRY_RUN; then echo; echo "Dry run — nothing was changed."; exit 0; fi
[[ ${#PROJECTS[@]} -gt 0 || ${#EXTRA_VOLUMES[@]} -gt 0 ]] || { summary; exit 1; }
confirm "Stop these projects here and migrate them to $TARGET?" || { echo "Canceled"; exit 0; }

# ---------------------------------------------------------------------------
# Migration, one project at a time. A failing project is restarted on this
# host and reported; the others carry on.
# ---------------------------------------------------------------------------

declare -A COPIED_PATHS=() COPIED_VOLUMES=() COPIED_IMAGES=()

already_copied() {   # path covered by a path copied earlier for another project?
    local kept
    for kept in "${!COPIED_PATHS[@]}"; do
        [[ $1 == "$kept" || $1 == "$kept"/* ]] && return 0
    done
    return 1
}

copy_path() {
    local path=$1
    FAIL_STEP="copying $path"
    if already_copied "$path"; then echo "Already copied: $path"; return 0; fi
    info "Copying $path"
    remote mkdir -p "$(dirname "$path")" || return 1
    if [[ -d $path ]]; then
        "${RSYNC[@]}" "$path/" "$TARGET:$path/" || return 1
    else
        "${RSYNC[@]}" "$path" "$TARGET:$path" || return 1
    fi
    COPIED_PATHS[$path]=1
}

copy_volume() {
    local vol=$1 src dst l
    local -a labels label_args=()
    FAIL_STEP="copying volume $vol"
    [[ -n ${COPIED_VOLUMES[$vol]:-} ]] && { echo "Already copied: volume $vol"; return 0; }
    info "Copying volume $vol"
    if ! remote docker volume inspect "$vol" >/dev/null 2>&1; then
        mapfile -t labels < <(docker volume inspect -f '{{range $k, $v := .Labels}}{{$k}}={{$v}}{{"\n"}}{{end}}' "$vol" | sed '/^$/d')
        for l in "${labels[@]}"; do label_args+=(--label "$l"); done
        remote docker volume create "${label_args[@]}" "$vol" >/dev/null || return 1
    fi
    src=$(docker volume inspect -f '{{.Mountpoint}}' "$vol") || return 1
    dst=$(remote docker volume inspect -f '{{.Mountpoint}}' "$vol") || return 1
    "${RSYNC[@]}" "$src/" "$TARGET:$dst/" || return 1
    COPIED_VOLUMES[$vol]=1
}

migrate_project() {
    local p=$1 path vol img f
    local -a running images=() args

    mapfile -t running < <(lines "${P_RUNNING[$p]}")
    if [[ ${#running[@]} -gt 0 ]]; then
        FAIL_STEP="stopping its containers"; info "[$p] stopping ${#running[@]} container(s) on this host"
        STOPPED_CONTAINERS=("${running[@]}")
        docker stop "${running[@]}" >/dev/null || return 1
    fi

    while IFS= read -r path; do copy_path "$path" || return 1; done < <(lines "${P_PATHS[$p]}")
    while IFS= read -r vol; do copy_volume "$vol" || return 1; done < <(lines "${P_VOLUMES[$p]}")

    while IFS= read -r img; do
        [[ -z ${COPIED_IMAGES[$img]:-} ]] && images+=("$img")
    done < <(lines "${P_IMAGES[$p]}")
    if [[ ${#images[@]} -gt 0 ]]; then
        FAIL_STEP="transferring images"; info "[$p] transferring ${#images[@]} image(s)"
        docker save "${images[@]}" | ssh "${SSH_OPTS[@]}" "$TARGET" "$REMOTE_SUDO docker load" || return 1
        for img in "${images[@]}"; do COPIED_IMAGES[$img]=1; done
    fi

    if $NO_START; then
        :
    elif [[ ${#running[@]} -eq 0 ]]; then
        echo "[$p] not started on $TARGET (it was not running here)"
    else
        FAIL_STEP="starting it on $TARGET"; info "[$p] starting on $TARGET"
        args=(docker compose --project-directory "${P_DIR[$p]}" -p "$p")
        while IFS= read -r f; do args+=(-f "$f"); done < <(lines "${P_FILES[$p]}")
        remote "${args[@]}" up -d || return 1
    fi
}

for p in "${PROJECTS[@]}"; do
    if migrate_project "$p"; then
        MIGRATED+=("$p")
        if $RESTART_SOURCE && [[ ${#STOPPED_CONTAINERS[@]} -gt 0 ]]; then
            docker start "${STOPPED_CONTAINERS[@]}" >/dev/null || warn "[$p] could not start the source containers again"
        else
            LEFT_STOPPED+=("${STOPPED_CONTAINERS[@]}")
        fi
    else
        failed "$p" "$FAIL_STEP failed (see the output above)"
        warn "[$p] $FAIL_STEP failed — restarting it on this host and continuing with the rest"
        if [[ ${#STOPPED_CONTAINERS[@]} -gt 0 ]]; then
            docker start "${STOPPED_CONTAINERS[@]}" >/dev/null || warn "[$p] could not restart: ${STOPPED_CONTAINERS[*]}"
        fi
    fi
    STOPPED_CONTAINERS=()
done

# Other volumes. Containers outside compose that use a volume are stopped
# while it is copied and started again afterwards (they stay on this host);
# swarm tasks would just be restarted by swarm, so those are copied live.
for vol in "${EXTRA_VOLUMES[@]}"; do
    stop=(); live=()
    while IFS='|' read -r id service; do
        [[ -n $id ]] || continue
        if [[ -n $service ]]; then live+=("$service"); else stop+=("$id"); fi
    done < <(docker ps --filter "volume=$vol" --format '{{.ID}}|{{.Label "com.docker.swarm.service.name"}}')

    if [[ ${#stop[@]} -gt 0 ]]; then
        info "Stopping ${#stop[@]} container(s) using volume $vol while it is copied"
        STOPPED_CONTAINERS=("${stop[@]}")
        docker stop "${stop[@]}" >/dev/null || warn "could not stop all containers using $vol"
    fi
    if copy_volume "$vol"; then
        if [[ ${#live[@]} -gt 0 ]]; then
            MIGRATED+=("volume $vol (data only; copied while swarm service ${live[*]} was running — check it)")
        else
            MIGRATED+=("volume $vol (data only)")
        fi
    else
        failed "volume $vol" "$FAIL_STEP failed (see the output above)"
        warn "volume $vol could not be copied — continuing with the rest"
    fi
    if [[ ${#STOPPED_CONTAINERS[@]} -gt 0 ]]; then
        docker start "${STOPPED_CONTAINERS[@]}" >/dev/null || warn "could not restart: ${STOPPED_CONTAINERS[*]}"
        STOPPED_CONTAINERS=()
    fi
done

summary && exit 0 || exit 1
