#!/usr/bin/env bash
# Run a long job on a remote box so it survives disconnects, and watch it from your agent.
#   train.sh gpus                       show GPUs, mark which are FREE
#   train.sh run <gpu> <tag> <args...>  launch on <gpu> in a detached tmux session, logging to a file
#   train.sh watch <tag>                stream milestones until the run ends (crash or done)
#   train.sh cp <local> <remote>        copy a file into the repo (remote is repo-relative)
#   train.sh ssh [cmd...]               anything else: git pull/status, tail a log, tmux ls/kill
set -uo pipefail

# ---- CONFIG: edit for your box (see ADAPTING.md before changing the engine below) ----
HOST=mybox                              # ssh alias or user@host (set up in ~/.ssh/config)
REPO=dev/myproject                      # repo path on the remote, relative to home
RUNS=runs                               # logs + launch scripts live here, relative to home
SETUP=''                                # optional line sourced before launch, e.g. 'conda activate myenv'
LAUNCH='python train.py'                # command to run. {tag} -> the run tag; your run args are appended
STEP_RE='REPLACE_ME'                    # grep regex meaning "the job is really running now" (set during adapt)
# ---- end config ----

# ssh wrapper: never prompt for input, give up quickly if the box is unreachable
csh() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST" "$@"; }

case ${1:-} in
gpus)  # a GPU is FREE if it has little memory used and is idle; you read this and pick one
  csh "nvidia-smi --query-gpu=index,memory.used,utilization.gpu --format=csv,noheader,nounits" |
    awk -F', *' '{printf "GPU %s: %6s MiB %4s%%   %s\n", $1,$2,$3, ($2<1024 && $3<5 ? "FREE":"busy")}'
  ;;
run)
  gpu=${2:?gpu} tag=${3:?tag}; shift 3
  # seatbelt: refuse a GPU that already has a job on it (don't OOM someone)
  used=$(csh "nvidia-smi -i $gpu --query-gpu=memory.used --format=csv,noheader,nounits")
  [ "${used:-9999}" -lt 1024 ] || { echo "GPU $gpu has ${used} MiB used - not free. Check 'train.sh gpus'."; exit 1; }
  csh "tmux has-session -t $tag 2>/dev/null" && { echo "tmux session '$tag' exists - pick another tag"; exit 1; }
  launch=${LAUNCH//\{tag\}/$tag}
  # write the launch script on the remote, then run it detached in tmux, tee'd to a log.
  # the git lines record exactly what was run - the log is the only record of the live tree.
  # %q keeps each run arg one token; everything below $(...) and \$(...) runs on the remote.
  csh "mkdir -p ~/$RUNS && cat > ~/$RUNS/$tag.sh" <<EOF
cd ~/$REPO || exit 1
echo "=== $tag @ \$(git rev-parse --abbrev-ref HEAD 2>/dev/null) \$(git rev-parse --short HEAD 2>/dev/null) ==="
git status --short 2>/dev/null
$SETUP
export CUDA_VISIBLE_DEVICES=$gpu TAG=$tag
exec $launch $(printf '%q ' "$@")
EOF
  csh "tmux new-session -d -s $tag 'bash ~/$RUNS/$tag.sh 2>&1 | tee ~/$RUNS/$tag.log' && echo started $tag on GPU $gpu"
  ;;
watch)  # milestones for a poller: RUNNING once, RUN ENDED on session death
  tag=${2:?tag}; stepping=0
  while true; do
    s=$(csh "tmux has-session -t $tag 2>/dev/null && echo up || echo down" 2>/dev/null) || s=""
    case "$s" in
      *down*) echo "$(date -u +%FT%TZ) RUN ENDED:"; csh "tail -6 ~/$RUNS/$tag.log"; exit 0;;
      *up*)
        if [ "$stepping" = 0 ]; then
          p=$(csh "grep -aE '$STEP_RE' ~/$RUNS/$tag.log | tr '\r' '\n' | tail -1" 2>/dev/null) || true
          [ -n "$p" ] && { echo "$(date -u +%FT%TZ) RUNNING: $p"; stepping=1; }
        fi;;
      *) echo "$(date -u +%FT%TZ) remote unreachable (VPN/network?), retrying";;
    esac
    sleep 180
  done
  ;;
cp)  # ship a local file (e.g. a checkpoint) into the repo; <remote> is repo-relative
  src=${2:?local} dst=${3:?remote-path-under-repo}
  csh "mkdir -p $REPO/\$(dirname '$dst')"
  scp -o BatchMode=yes "$src" "$HOST:$REPO/$dst"
  ;;
ssh)  shift; csh "$@";;
*)    sed -n '2,7p' "$0";;
esac
