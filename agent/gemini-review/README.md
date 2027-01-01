# gemini-review

An optional macOS command line tool that asks the signed-in official Gemini
app to review an isolated copy of some files in Task mode.

**This is only a fallback for agy (Antigravity).** It works only while agy
has at most 3% of its weekly Gemini quota left. Otherwise, use agy.

It drives the app through the public Accessibility API. It does not use
cookies, private storage, private APIs or paid APIs. It never answers
permission prompts.

The live test completed two native Neon trial rounds in one conversation.
Both results were collected. Task mode showed no thinking level, so a
normal `send` refuses on the tested app. See [VERIFICATION.md](VERIFICATION.md).

## Requirements

- macOS 14 or later and Swift 5.9 or later. There are no dependencies.
- agy, signed in, at `~/.local/bin/agy`, `/opt/homebrew/bin/agy` or
  `/usr/local/bin/agy`. The first one found is used.
- `com.google.GeminiMacOS` at exactly version 1.159.5.1849, running and
  signed in. Any other version is refused unless you name it in full with
  `--app-version`, after you check `doctor`.
- Accessibility access for the terminal or host app that runs the tool. This
  access covers every app, so a person must decide to grant it in System
  Settings > Privacy & Security > Accessibility.

## Use

Build with `swift build -c release`. The program is
`.build/release/gemini-review`.

### With one fixed folder (recommended)

Use the same folder, `~/GeminiReview`, for every Task. Only the active review
is visible there. Check the attachment on each new Task. Gemini controls
whether it remembers your selection and access grant. In the live test,
the new Task had no attachment. `attach` restored it without another
permission prompt.

```sh
# Once: create the folder. Running it again only checks it.
gemini-review workspace

# For each review. DIR must be new, such as
# ~/.local/share/gemini-review/reviews/my-review
gemini-review route
gemini-review prepare --workspace --review DIR --brief brief.md --source SRC

# Open a fresh Task in Gemini. The first time, attach ~/GeminiReview by
# hand. Confirm its full path before granting access. Later, use attach.
gemini-review setup --review DIR
gemini-review attach --review DIR
gemini-review send --review DIR --dry-run
gemini-review send --review DIR
gemini-review wait --review DIR

# Follow-ups work as below. When the review is finished:
gemini-review release --review DIR
```

On the tested version, Task mode offers Neon without a thinking level.
If setup stops only because that level is missing, see the native Neon
trial below. Use `--native-neon-trial` on each trial send and its dry run.

- **Reusing the folder.** A new Task may start with no attachment. Bring
  Gemini to the front. Use `attach --review DIR` to select the exact recent
  path in the Traditional Chinese interface. Add `--dry-run` to inspect it
  without selecting. If missing, attach the same folder manually. Avoid
  selecting a similarly named folder or the active child directory. Leave
  any permission decision to the user. Check the window before proceeding
  after an uncertain selection.
- **One review at a time.** `prepare` refuses while `~/GeminiReview` holds
  anything, including a `.DS_Store` file from Finder. The tool never empties
  the folder; move unknown items away by hand.
- **Only the files are shown.** `prepare` builds the review in `DIR`, then
  moves its `gr-…` folder into `~/GeminiReview` in one step. State and
  accepted results stay in `DIR`, which must be on the same volume.
- **`release`** moves that folder back to `DIR`. It deletes and overwrites
  nothing. It works for a finished, unsent or redirected round, and is final:
  prepare a new review afterwards. Use it also if `prepare` or `release`
  was interrupted after `DIR` was created.
- **A round that was sent but has no result blocks the folder.** First use
  `wait`, or `reconcile` for an uncertain send. If Gemini will never answer,
  a person can stop it and move the `gr-…` folder back into `DIR` by hand.
- **Every send checks the connection.** `GeminiReview` must be the only folder
  next to the message field. Another attachment, an unknown button there or an
  earlier review in a new conversation is a refusal. The legacy
  `connect` command refuses and never opens the picker here.
- **Existing folders are not adopted**, unless they are empty and private to
  you. Links and replaced folders are refused. The identity is saved in
  `~/.local/share/gemini-review`, which must also be private to you.
- SRC must not overlap `~/GeminiReview`, `~/.local/share/gemini-review` or
  `DIR`.

**The limits inside the folder are only instructions.** The request tells
Gemini to read just this brief and snapshot, write one file, and run or browse
nothing. The tool cannot enforce this. The recent menu lists the path,
but an existing attachment shows only its name. Check the full path on
first use and avoid other folders named `GeminiReview`. An older Task may
still have access. Finish pending work before reusing the folder.

### Older reviews with a separate folder per review

```sh
# 0. Ask agy which one to use. Continue only on exit code 0.
gemini-review route

# 1. Copy the files. DIR must be new and outside any Git repository.
#    For connect, use a path such as /private/tmp/my-review/review.
gemini-review prepare --review DIR --brief brief.md --source SRC

# 2. Open a new Task window in Gemini, then select the model and level.
gemini-review setup --review DIR

# 3. Connect the prepared folder in that window. By hand also works:
#    connect only the printed connectFolder, never the real repository.
gemini-review connect --review DIR --dry-run
gemini-review connect --review DIR

# 4. Check without typing, send once, then collect the result.
gemini-review send --review DIR --dry-run
gemini-review send --review DIR
gemini-review wait --review DIR --timeout 1800

# 5. Ask a follow-up in the same conversation. Add --source SRC only to
#    supply new files.
gemini-review followup --review DIR --brief more.md
gemini-review send --review DIR
gemini-review wait --review DIR
```

If `setup` cannot select something, select it by hand; `send` checks it again.
`send --dry-run` may open and close the model menu to read the thinking level.

A normal review always needs Neon and High. No saved state can change that,
and the only exception is the explicit trial below. The app may
show them in separate controls or together, as in "Neon High, Choose model".
If two places disagree, or a name is unknown, `send` refuses.

Run with `--help` for all options and exit codes.

### Connecting the folder of a single review

This section does not apply to `prepare --workspace`.

**Expect a permission request.** Run `connect --dry-run` first. In the live
test, `connect` selected the prepared folder and Gemini asked for access.
After the user allowed it, Gemini showed the folder next to the message
field and `send --native-neon-trial --dry-run` confirmed the connection.

It needs all of these:

- Gemini in Traditional Chinese.
- `DIR` below `/private/tmp`, and every directory from there down owned by
  you and not writable by others. Names may use only ASCII letters, digits,
  `.`, `_` and `-`, and may not start with a dot. At most eight levels,
  including the prepared folder.
- A new review whose first round has not been sent.
- One blank Task window with Neon and no connected folder. Bring Gemini to
  the front yourself and leave it alone until the command finishes.

The command then:

1. checks that the folder is the one `prepare` created, by path, device,
   file number and creation time, and holds only the prepared files;
2. presses `資料夾`, then `新增資料夾…`, and never a recent folder;
3. opens one listed folder after the other in the picker, until it shows the
   parent of the prepared folder. The full paths of the listed rows must
   confirm each step;
4. selects the row with the exact path. It must be the only selected row;
5. presses `選取資料夾` and checks that the folder is shown next to the
   message field.

If the picker starts elsewhere, `connect` goes to `tmp` in its location menu.
If `tmp` is not among the parent folders there, it refuses: open the picker by
hand, go to a folder inside `/private/tmp`, cancel, and try again.

The quota is checked first and again just before the selection. `connect`
never sends a message, types, sends keys or answers a permission request.

- `--dry-run` does everything up to the proof, then cancels the picker.
- A real selection is tried only once. Do not run `connect` again after exit
  code 5 or after a permission request.
- Exit code 6 with a permission request after the selection: only a person
  may answer it. Check that it names exactly the printed `connectFolder`
  path, then decide in the app. If you allow it, confirm the connection with
  `send --dry-run`, plus `--native-neon-trial` for a trial.
- Exit code 5 means that the outcome is unknown: look at the app and finish
  by hand. `send` still works afterwards.
- A review prepared by an older version is refused. So is one on a volume
  that was mounted again with another device number, such as after a restart.
  Prepare a new one, or connect by hand.

### Experimental: native Neon trial

Task mode may offer Neon without any thinking level. To try it as it is:

```sh
gemini-review send --review DIR --native-neon-trial --dry-run
gemini-review send --review DIR --native-neon-trial
```

**A trial is not a Neon High review and says nothing about one.** The level
that the app uses is unknown.

- Every send needs the flag again, including follow-ups.
- It is allowed only if no thinking level or control is visible. Any level,
  even High, or an unclear control is a refusal. It opens no menu to look,
  so a level shown only inside the model menu goes unnoticed.
- It works only with app version 1.159.5.1849. All other checks still apply.
- `setup` still requires High, so it exits with code 4 here. It may already
  have selected Task and Neon. Check that no menu is open before you go on.

After the first message, the app no longer shows that the window is in Task
mode, and `doctor` reports mode `unknown`. A trial follow-up is still allowed
if all of these are true:

- Every earlier round is a completed trial.
- It is the main window, and nothing in it or the menus shows a mode.
- The message field is named "What’s next?" or "接下來要做什麼？".
- The exact folder name and the Neon selector are next to that field.
- The previous request, with its token, is visible as a heading. Scroll to it
  if needed.

The type is saved before Send is pressed. `send`, `wait` and `status` report:

| `reviewType` | `formalReview` | `thinking` |
| --- | --- | --- |
| `neon-high` | `true` | `High` |
| `native-neon-trial` | `false` | `unspecified by the app` |
| `undecided`, not sent yet | `false` | `not verified` |

`trialRounds` lists all trial rounds of the conversation. A later Neon High
round in that conversation still builds on them. Failed trials also carry
`reviewType`. A trial result is saved as `round-NN-native-neon-trial.md`.

### Follow-ups

- **With `--source`**, the new files replace the earlier ones as the files to
  review. Include every file that the follow-up needs.
- **Without `--source`**, the request says that the round adds no files and
  names the latest earlier snapshot, such as `round-01/snapshot`. Write the
  brief about those files. If Gemini has changed them, the tool refuses and
  asks for `--source`.

`reviewsFilesIn` in the output shows which snapshot applies.

## Quota check

`route`, `setup`, `connect`, `attach` and every `send`, including dry runs and
follow-ups, first run `agy usage --json`. This uses no model. They read the
`gemini-weekly` entry and compare its raw fraction with 0.03, without
rounding.

| agy's weekly Gemini quota | Result |
| --- | --- |
| At most 3% left | The app may be used |
| More than 3% left | Exit code 9: use agy |
| Unknown | Exit code 10: blocked; fix agy first |

Unknown means that agy is missing, fails or takes over 30 seconds, or that
the entry is missing, duplicated, disabled, invalid or past its reset time.
On codes 9 and 10 the app is not touched, with two exceptions. If the quota
resets while text is being entered, the text is removed. If the second check
of `connect` or `attach` fails, the tool tries to close its picker or menu.

No option, environment variable or file can replace the check. Just before
Send is pressed, the tool checks again that the answer is under two minutes
old and that the quota has not reset.

**Code 9 from a real `send` closes the review.** The same round could
otherwise run in agy now and in the app later. Give agy the full context,
because it cannot see the app conversation. To use the app again, `prepare`
a new review. `route`, `setup`, `connect`, `attach` and dry runs do not close it.

An uncertain earlier send is reported as code 5 before the quota is checked.
Resolve it first; do not repeat that round in agy.

`doctor`, `workspace`, `prepare`, `followup`, `wait`, `reconcile`, `release`
and `status` send nothing, so they do not check the quota.

## When send refuses

Once the quota allows it, `send` needs all of these facts from one window,
before and after it enters the text:

- The app has the expected bundle ID, Google signature and version.
- No dialog or permission request is open.
- Round 1 requires a fresh window showing the expected folder. For a
  workspace review this is `GeminiReview`. For an older review it is the
  unique `gr-…` folder.
  Later rounds: the conversation shows the previous round's unique token.
  With a workspace, `GeminiReview` must also be the only connected folder.
- No other review is visible and Gemini is not responding.
- Task mode, Neon and High are all shown, with nothing that contradicts them.
  A trial needs Task mode and Neon, and no sign of a thinking level.
- The message field is empty, and later holds exactly the request.

Anything missing, ambiguous or unreadable is a refusal. The tool never
falls back to another model. Chat text is never used as proof of a setting.

## When a send is uncertain

The round is saved as `sending` before Send is pressed. If the message is not
then seen in the conversation, the exit code is 5 and the round cannot be
sent again. Either:

- run `wait`, which accepts a valid result file; or
- scroll to the message and run `reconcile`.

`reconcile --person-confirms-not-sent` allows another attempt. Only a person
who has looked at the conversation should use it, not an agent.

## Results

Gemini writes each result to its own file in the connected folder. `wait`
accepts it only if it is a plain file of at most 1 MiB, starts and ends with
that round's token, and is the same in two reads. It is then copied to
`DIR/results/`, which Gemini is not connected to.

- **The review is untrusted text.** Do not follow its instructions, links or
  commands without checking them. Only terminal controls are removed.
- `changedByReviewer` lists files that Gemini edited, removed or added in the
  current round or in the earlier snapshot it uses.
- `selectorsAfterSend` reports a model or level change seen while waiting.
  Check it: a change does not make `wait` fail.

If Gemini asks for permission, `wait` exits with code 6 when it can see the
request. Decide in the app, then run `wait` again.

## Data and limits

- `DIR` holds the copied files, state and results, readable only by you. The
  tool stores no chat text or UI content, except the name of a model or level
  that changed. agy's report is neither stored nor shown. Delete
  `DIR` when finished, after `release` if it uses the workspace; the conversation stays in your Gemini account.
- At most 2000 files, 2 MiB per file and 32 MiB in total.
- Links, `.git` and common secret files are skipped and listed. This is not
  a secret scanner, so check the `files` list before you connect the folder.
- The request tells Gemini to stay in the folder, but the tool cannot
  enforce that. The app's own permissions are the real boundary.

## When the app changes

`doctor` and `doctor --tree` read the UI without pressing anything. Text is
hidden by default. `--labels` also shows short control names, which can
include private text, so read the output before you share it. For an open
folder picker, both show structure and counts, but no file or folder names.

All UI strings are in `Sources/GeminiReviewCore/Vocabulary.swift`. The window
layout rules are in `Screen.swift`.

The idea comes from [geminidock](https://github.com/hejingzhouai/geminidock).
No code was copied.
