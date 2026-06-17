# Adapting this skill to a project

You are an agent setting this skill up for the current project. `train.sh` is a starting
point: fill in the config and adjust the launch command and the log signal so the
commands work here, while keeping the pillars below intact.

## The pillars (invariants, never break these)

These are the load-bearing ideas. Everything else is yours to change. If an adaptation
violates one of these, it has broken the skill, not adapted it.

1. **The job outlives the connection.** The real work always runs in a detached session
   (tmux) with stdout/stderr tee'd to a logfile on the remote. Never run the real job in
   the foreground of an ssh call, where it dies when the call returns or the link drops.
2. **Liveness is the crash signal; grep is the progress signal.** Detect "ended" by the
   session dying, never by matching an error string. The error that kills a job often
   never prints. Use grep only to confirm positive progress. Do not invert these.
3. **The log is the record.** Record what actually ran (git branch, commit, dirty state,
   the resolved command) into the log head. A live working tree is not a pinned commit.
4. **Don't step on a shared machine.** Refuse to launch onto an occupied GPU. Don't
   auto-pick; the agent reads the table and chooses. Never touch a job you didn't start.
5. **The engine is harness-neutral.** Keep `train.sh` pure bash with no agent-API calls.
   Only the way `watch`'s milestone lines reach the model is harness-specific, and that
   lives in the docs, not in the script.
6. **Configure, don't fork.** Specialize through the CONFIG block, the `LAUNCH` template,
   and `STEP_RE`. If you find yourself rewriting the `case` statement, stop and
   reconsider. That usually means a pillar is about to be broken.

## What to resolve

Gather these by asking the user and by inspecting the project (its README, train
command, env setup, a sample log). Do not guess; a wrong value here wastes a real GPU.

- **`HOST`**: the ssh alias or `user@host`. Confirm `ssh <host> true` works (set up
  `~/.ssh/config` and keys first if not). If the box needs a VPN, note it in the doc.
- **`REPO`**: the repo path on the remote, relative to the home dir. Confirm it exists
  and is the right branch: `train.sh ssh 'cd ~/<REPO> && git status -sb'`.
- **`RUNS`**: where logs and launch scripts should live on the remote (default `runs`).
- **`SETUP`**: the one line that prepares the environment before launch (e.g.
  `conda activate myenv`, `source scripts/env.sh`, `module load cuda`). Empty if none.
- **`LAUNCH`**: the command that starts the job. Use `{tag}` where the run name belongs
  and let the run args be appended. The run also exports `TAG` and `CUDA_VISIBLE_DEVICES`
  for any wrapper script. Bake constant flags in here; pass per-run science as args.
- **`STEP_RE`**: a regex that appears in the log only once the job is truly stepping
  (e.g. `it/s` for a tqdm bar, `Learning iteration` for a specific trainer, `loss=`).
  Get it from a real log line, not a guess. This is the positive-progress signal only;
  the crash signal is session death and needs no config.

## Wire it to the host harness

The engine is the same everywhere; only how `watch` keeps the model informed differs.

- **Claude Code:** drive `train.sh watch <tag>` with the Monitor tool, `persistent: true`,
  so the run outlasts Monitor's 1h cap and the model is woken only on a milestone line.
- **Other harnesses (Codex, etc.):** drive the same `watch` command from that harness's
  background-process / poll mechanism, or have the agent periodically run
  `train.sh ssh 'tail -n 20 ~/<RUNS>/<tag>.log'` plus a session-liveness check.

Update the "Workflow" step 3 in `SKILL.md` to match the harness you are installing into.

## Verify before declaring it done

1. `train.sh gpus` returns the real GPU table (proves HOST/connection).
2. Dry-run the launch script generation without consuming a GPU: run on a free GPU with
   a trivial tag and a short or `--help`-style command, OR inspect the generated script:
   `train.sh ssh 'cat ~/<RUNS>/<tag>.sh'` after a `run`, and check `cd`, `SETUP`, the
   exported vars, and the `exec` line are all correct.
3. `train.sh watch <tag>` prints `RUNNING` once the log shows progress, and flips to
   `RUN ENDED` when you kill the session (`train.sh ssh tmux kill-session -t <tag>`).
4. Only then tell the user it is ready, and summarize the config you set.

## Tailor anything else the workflow needs

Beyond config, the workflow may want extra subcommands (e.g. pull a checkpoint back,
launch a benchmark after training, tail multiple runs). Add them as new `case` arms that
respect the pillars. Keep each one small and self-contained.
Drop subcommands that don't apply (e.g. `gpus` for a single-GPU box).
