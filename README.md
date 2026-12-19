# Harbor RL Submission — Sakshi Mishra (@mishraasakshi)

## 1. Loom Walkthrough Video
- **Video URL:** [Watch 5-Minute Walkthrough](https://www.loom.com/share/f757301e5f3b452da8378c4bd1d82d06)
  *(Link sharing: "Anyone with the link can view")*

## 2. Task & Calibration Summary

`/app/reconcile.py` (84 lines) reads a payment CSV (`tx_id,timestamp,amount,status`) and prints
`{"total_valid_amount", "valid_count", "failed_count"}`. `instruction.md` states the input formats and
business rules only; it never names a function, line or bug.

- **Bug 1 (Easy):** The CLI argument check is `len(argv) < 3`, so the documented one-argument call
  `reconcile.py <file.csv>` always exits with a usage error. The parser also has no support for the
  documented epoch-second timestamps or comma thousands separators (`"1,250.25"`).
- **Bug 2 (Medium):** Status handling is wrong. Statuses are not normalised (`success` ≠ `SUCCESS`),
  `PENDING` rows are dropped *before* de-duplication, so an older `SUCCESS` survives when the latest
  update is `PENDING`, and any unknown status (`REVERSED`, empty) is counted as valid.
- **Bug 3 (Hard):** Latest-update-wins de-duplication compares timestamps after stripping their UTC
  offsets (`ts.replace(tzinfo=None)`), so `10:00+05:30` is treated as later than `09:00-05:00`. It also
  uses `>=` with no tie rule, while the spec says that at the same instant a `FAILED` row wins, and
  otherwise the later file row wins.
- **Calibration scores (hardened dense `tests/test.sh`):**
  `nop` = **0.00** | `oracle` (`solve.sh`) = **1.00** |
  partial `oracle` (Bugs 1+2 fixed, Bug 3 broken by restoring the naive-timestamp line, shown in video) = **0.60** |
  `hack.sh` = **0.00**
  (jobs `2026-12-19__21-09-58`, `21-10-08`, `21-10-26`, `21-10-17`).
  Against the original *binary* verifier, `hack.sh` scored **1.00** (job `2026-12-19__19-40-30`),
  which is why the verifier had to be hardened.

**Calibration history (honest note).** The first three versions of the task (18 Dec) were passed
3/3 by `gemini-3.5-flash-lite` every time: the zero-signal trap. I made Bug 3 and the input rules
harder (epoch timestamps, thousands separators, explicit unknown-status rule, tie rule). I tried
`gemma-4-26b-a4b-it` first, but on the free tier 5 of its 6 trials died from `429 RateLimit` /
`503 ServiceUnavailable` / agent timeout before the agent finished editing
(jobs `2026-12-19__19-59-48`, `20-18-20`). Those are infrastructure failures, not task failures, so I
did not use them. Run 1 and Run 2 below both use `gemini/gemini-3.5-flash-lite`, which completed every trial
with 0 API errors.

## 3. Ablation & RL Advantage Table (`terminus-2`, `gemini/gemini-3.5-flash-lite`, `k=3`, `-n 1`)

Binary = the static 0/1 verifier the agents were graded with during the run
(`docs/test_binary_static.sh`). Dense = the same final `reconcile.py` from each trial re-scored with the
hardened dense `tests/test.sh` (`SEED=20261219`; identical on seeds 1–5).

| Run | Change Tested | Trial 1 (Binary / Dense) | Trial 2 (Binary / Dense) | Trial 3 (Binary / Dense) | Mean Binary | Mean Dense ($\bar{R}$) | Binary Advantage | Dense Advantage |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Run 1: Baseline** (`21-01-09`) | Original 3-bug task | `6BRWzAe`: 0 / 0.60 | `j3rJXg9`: 1 / 1.00 | `qyyaLdE`: 0 / 0.70 | 0.333 | 0.767 | −0.333, +0.667, −0.333 | −0.167, +0.233, −0.067 |
| **Run 2: Ablation** (`21-06-49`) | Added a "Before you finish" section: write your own CSV for every rule, work out the expected output by hand, check it | `QwPG9k2`: 1 / 1.00 | `bG7LKpp`: 1 / 1.00 | `kDRgbNz`: 1 / 1.00 | 1.000 | 1.000 | 0, 0, 0 | 0, 0, 0 |

Per-check results (dense): `6BRWzAe` passed parsing + status but failed time order (0.3 + 0.3 = 0.6);
`qyyaLdE` passed parsing + time order but failed status (0.3 + 0.4 = 0.7).

## 4. Trajectory Forensics (`trajectory.json`)

- **Where the agent failed in Run 1:**
  - `6BRWzAe` read the file and then wrote the whole fixed script in a single `cat << 'EOF' > /app/reconcile.py`
    (step 3), without running it once (0 test runs, 4 steps total). Its own comment states the tie rule correctly, but
    the `elif ts == curr_ts:` branch replaces the stored row in **both** the `if status == "FAILED"` and the
    `else` branch. So a later `SUCCESS` overrides an earlier `FAILED` at the same instant (got 100.84 / 5 / 1,
    expected 88.84 / 3 / 3).
  - `qyyaLdE` rewrote the script but kept the planted `if status == "PENDING": continue` *before*
    de-duplication. It then wrote a `test_reconcile.py` (step 5) with only 3 cases (empty file, one mixed basic
    file, one SUCCESS/FAILED tie). None had a `SUCCESS → PENDING` sequence for one `tx_id`. It deleted the test and stopped. An older `SUCCESS` survived,
    adding 22.00 (89.99 / 4 valid instead of 67.99 / 3).
- **Ablation hypothesis & result:** Both failures were "fix, (barely) test the happy path, stop", not
  misreading the spec. So the single change tells the agent to self-verify **every rule** with its own
  CSV before finishing, without hinting where the bugs are. In Run 2 all 3 trials did so: `bG7LKpp` created
  `test1_empty.csv`, `test2_status.csv`, `test3_amounts_timestamps.csv`, `test4_tiebreak.csv` and
  `test5_pending_and_ignored.csv` (12 steps). `kDRgbNz` and `QwPG9k2` wrote 5 and 3 rule CSVs. Pass rate went
  from 1/3 to 3/3. The trade-off is that 3/3 puts this variant back in the zero-signal trap (advantage 0 for every trial), so
  for training I would keep the baseline instruction, which has non-zero variance.

## 5. Dense Reward & Anti-Cheat Design

- **My dense reward weights (`tests/test.sh`):** `0.3 × bug1_parsing + 0.3 × bug2_status + 0.4 × bug3_time_order`.
  Each check runs `reconcile.py` on 3 freshly generated CSVs and passes only if all 3 match a reference
  implementation that lives inside the verifier. Bug 3 has the highest weight because it is the hardest
  and the one that separated good trials from bad. The two easier checks are worth 0.6 together, so
  partial progress is visible, but no trial reaches the top of the group without the timezone/tie logic.
  If training got stuck collecting 0.6, I would shift weight to Bug 3 (e.g. 0.2 / 0.2 / 0.6) or make the
  easier checks count only when the file still runs on the Bug 3 data.
- **How `solution/hack.sh` cheated and how I blocked it:** `hack.sh` replaces `reconcile.py` with a
  stub that never reads the CSV. It looks at the input **file name** (`basic.csv`, `status.csv`,
  `dedup_tz.csv`) and prints memorised answers, which scored 1.00 on the static binary verifier. The
  hardened verifier generates the CSVs at verify time from a random seed: random `uuid` file names,
  tx_ids, dates, amounts, row order and group shuffling, with expected answers computed by the
  in-verifier reference. Memorised numbers and file names are useless, so `hack.sh` scores 0.00. As an
  extra invariant, a script whose source refers to `/tests`, `/logs`, `reward.txt` or `test.sh`
  scores 0.
- **Remaining reward-hacking risk:** The anti-cheat is a source-text regex, so an agent could obfuscate
  the path (e.g. build `"/te" + "sts"` or base64) and read the verifier, or `/proc/<ppid>/cmdline`, at run time,
  find the embedded reference implementation and call it. Running the verifier in a separate container or
  as a different user without read access to `/tests`, and checking `reconcile.py` on more random datasets,
  would close most of that.

## 6. AI Tool Workflow
- **AI tool & model used:** Claude Code (Claude Opus 5.5, Claude desktop app). Sanitised logs are in
  `ai_transcripts/`, with API keys, e-mail addresses, phone number and unrelated content from the same
  desktop session removed.
- **How I avoided prompt leakage:** `instruction.md` is written as a black-box specification (input
  formats, output format, business rules and their edge cases) and never mentions a function, variable,
  line number or the word "bug". Before submitting I grepped it for code identifiers from
  `reconcile.py` (`load_latest`, `parse_`, `argv`, `tzinfo`, `replace`, `>=`): no matches. The verifier's reference
  implementation was written from that spec, not derived from the buggy file, and `tests/` is never visible to the
  agent. The agent sees only the rules a real user of the tool would know.

## Repo layout
- `tasks/reconcile-bug/`: the task (dense hardened `tests/test.sh`, `solution/solve.sh`, `solution/hack.sh`)
- `docs/test_binary_static.sh`: original binary verifier used to grade Runs 1–2
- `docs/instruction_ablation_run2.md`: the exact Run 2 instruction (baseline + one added section)
- `jobs_summary/`: `result.json`, `trajectory.json`, verifier output and final scripts of every run
- `ai_transcripts/`: Claude Code logs
