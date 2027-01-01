# Verification

Date: 2027-01-01. Swift 6.4.4, arm64, macOS 27.2.

The debug build passed all 168 offline tests. The workspace checks below
cover the fixed folder. An earlier trial with a separate folder completed
two rounds in one conversation. The app did not expose a thinking level,
so the trial cannot establish Neon High behavior.

## Commands and results

Run from this directory:

| Command | Result |
| --- | --- |
| `rtk proxy swift build` | Build complete, no warnings |
| `rtk proxy swift test` | 168 tests, 0 failures |
| `rtk proxy .build/debug/gemini-review --help` | Help shown |
| `rtk proxy .build/debug/gemini-review route` | `"route" : "app"` |

The initial CLI checks preceded the trial option and `connect`. A later live quota
check also selected the app. Only offline tests covered exit codes 9 and 10.

## Live trial

The first send used the native Neon trial option. The follow-up used a
subsequent build with support for the conversation layout described below.
The operator connected only the prepared folder by hand.

| Round | Action | Result |
| --- | --- | --- |
| 1 | Dry run, send, wait | Collected a complete response |
| 2 | Follow up with revised files, dry run, send, wait | Collected a complete response in the same conversation |

Both rounds reported trial status. The tool detected no change to the
input files or visible selectors.

### Traditional Chinese interface on macOS 27.2.1 with Gemini 1.159.5.1849


- `setup` switched a new chat from Chat to Task and the model to Neon. It
  then refused, because no thinking level was found.
- `doctor` recognized the bundle and read the whole tree. It saw mode `task`,
  model Neon and no thinking level.
- The mode, model and connected folder are `AXButton` elements named by their
  description: `任務` (selected), `Neon，選取模型` and the exact folder name.
- The message field is an editable `AXTextArea` described as `指派任務`. It
  can lack `AXEnabled`, which the tool reads as disabled but does not require
  for this field.
- A screenshot of the Task model menu showed Neon checked, two other models
  and no level control.
- After the first trial message, the mode selector and the menu check mark
  were gone. The message field was described as `接下來要做什麼？`, the
  earlier request was an `AXHeading`, and `停止回覆` was shown while busy.

From the installed files:

- Both bundle versions are 1.159.5.1849, the identifier is
  `com.google.GeminiMacOS` and the Team ID is `EQHXZ8M8AV`.
- The app's resources contain `切換至對話`, `切換至任務`, `Send`, `停止`,
  `允許`, `%1$@ %2$@` for model with level, and `%@，選取模型`.

A string in the resources does not prove which control shows it.

The tests use a fake app with an invented window layout, a fake clock and
made-up quota reports in the observed agy format. They touch only temporary
directories, in the user's temporary directory and for `connect` in
`/private/tmp`, and one lock file. They remove the directories. They run
system tools such as `/bin/echo` in place of agy.

## Quota gate

| Report | Expected | Passed |
| --- | --- | --- |
| 0, 0.0299999999, 0.027316483, exactly 0.03 | App allowed | Yes |
| 0.0300000001, 0.0304, 0.5, 1 | 9, use agy | Yes |
| Other buckets at 0 or 1 | Ignored | Yes |
| Malformed, missing, wrong type or out of range | 10, blocked | Yes |
| Duplicate, second weekly entry or wrong window | 10, blocked | Yes |
| Disabled, failed status, expired or bad reset | 10, blocked | Yes |
| agy fails, times out, or answers too late | 10, blocked | Yes |

**A blocked send cannot reach the app.** `setup` and `send` need a
`QuotaPermit`, which only a passing report can create. For code 9 and each
malformed report, the tests run `route`, `setup`, a dry run and `send`. They
confirm that no UI driver was even created.

Other tests confirm that:

- a follow-up asks agy again and can be redirected;
- a redirected round can never be sent by the app later;
- an uncertain send is not redirected to agy;
- a quota reset during typing removes the text and sends nothing;
- made-up bypass options are rejected, and the report is never printed.

## Workspace folder

31 tests cover `workspace`, `prepare --workspace`, `attach` and `release`.
They use temporary directories with an injected home directory and a fake
app. Offline tests leave the real `~/GeminiReview` untouched.

| Area | Confirmed offline |
| --- | --- |
| Creation | Creates a private folder, then only verifies it. Refuses a folder with contents, a link, a file, open permissions, a replaced or missing folder, and any path option |
| Whole review | Two rounds in one conversation, release, then a second review. Only Send was pressed |
| Request | Names the exact brief, snapshot and result file below `gr-…`, and the limits on reading, writing and tools |
| One at a time | A second `prepare` is refused and creates nothing. A held lock is refused |
| Identity | Refuses a swapped, copied or linked review folder, a copied review directory and foreign items, before the quota query and any UI access. Foreign names are not printed |
| Late changes | A new item in the folder or a new attachment while the text is entered stops the send and removes the text |
| Release | Refused for `sending` and `sent`. Works for `ready`, `done` and `redirected`, and after an interrupted move. Overwrites nothing and leaves foreign items |
| Locations | Refuses a source or review directory that overlaps the folder, and a source that overlaps private review data |
| Connected folder | Refuses none, `Desktop`, similar names, a second attachment, an unknown button, and the name in chat text only. Follow-ups are checked too |
| Conversation | Refuses two matching windows, an earlier review and an ongoing conversation for a new review |
| `attach` | Requires a blank foreground Task and one exact recent path. Checks late changes and avoids retrying an uncertain selection |
| Draft | Ignores the mirrored draft value only on the immediate scroll parent. A draft cannot prove a send |
| `connect` | Refused without a quota query or UI access |
| Other reviews | Keep their request text and do not need the workspace |

### Live workspace checks

The debug build created a private folder and staged a test brief and one
text file. A second prepare attempt failed because the folder was occupied.
Before the folder was attached, the send dry run stopped with `no-target`.

The operator attached the dedicated folder. The first attempt to send
stopped before pressing Send because the scroll area mirrored the draft.
The fix ignores the duplicate value only on the immediate parent of the
composer. Other review IDs still block a new review.

One native Neon trial was sent. The returned text matched the sample
byte for byte. The tool detected no changes to the inputs or the visible
selectors. Release moved the review back to its private directory and
left the original workspace empty. A second review reused that directory.
After opening a new conversation and switching from Chat to Task, the
attachment was absent. The recent folder menu exposed the exact path
`~/GeminiReview` separately from the displayed name.

In the second Task, `attach --dry-run` stopped once when Gemini lost focus.
With Gemini in front, the dry run found the path and closed the menu.
Then `attach` reconnected the folder without another permission prompt.
The send dry run passed. The second review stayed unsent. After release,
the workspace was empty, with the same directory identity and private
permissions. Both archived samples matched the originals. This checks one
transition on Gemini 1.159.5.1849 in Traditional Chinese on macOS 27.2.1.

### How to check the workspace

1. Run `workspace` twice. Check that the folder is empty and private.
2. Prepare a harmless review with `--workspace`. Connect `~/GeminiReview` by
   hand in a new Task window and check the path in the permission request.
3. Run `send --dry-run`, plus `--native-neon-trial` for a trial. If it
   refuses with `no-target`, run `doctor --tree --labels` and compare the
   buttons beside the message field with the list below.
4. Confirm that the dry run stops if the expected attachment is missing or
   an unrelated attachment is present.
5. Finish one round and a follow-up, then run `release`. Check that the folder
   is empty and that `DIR` holds the review.
6. Prepare another review in a fresh Task. In the foreground, run
   `attach --review DIR --dry-run`, then `attach --review DIR`. Check for
   a permission request. Verify with a send dry run. Release the unsent
   review and confirm the same folder is empty.

The offline test models the following buttons beside the message field in
Gemini 1.159.5.1849: `附加`, `移除`, `GeminiReview`, `分享螢幕畫面`,
`Neon，選取模型` and `使用麥克風 (⌘D)`. Send replaces the microphone once there
is text. An offline test uses this layout for a dry run and a send. The tool
also accepts `使用麥克風` without the shortcut, which is a guess, and Stop. Any
other button, or a second share or microphone button, is a refusal.

The prompt cannot enforce file access limits. The recent menu exposes
the full home-relative path. An existing attachment shows only its label,
so the tool cannot distinguish two folders with the same name there.

The saved folder identity ignores the device number, which can change after a
restart. It prevents mistakes, not tampering by another program of this user.

## Folder connection

### Seen on the real app

The commissioning engineer ran the built command on macOS 27.2.1 with
Gemini 1.159.5.1849 in Traditional Chinese:

| Run | Result |
| --- | --- |
| `connect --dry-run` | `pathProven` was true and the picker was cancelled |
| `connect` | Pressed `選取資料夾`. Gemini then asked separately for folder access. The operator verified that the request named the exact path |
| `send --native-neon-trial --dry-run` with the access prompt still visible | Stopped with code 6 before entering text |
| `send --native-neon-trial --dry-run` after the user granted access | The folder label matched, the full path matched `connectFolder`, and the round stayed `ready` |
| Review without a creation record | Refused |
| Review with an unexpected extra file | Refused |

The request was an `AXSheet` described as `提示`, with the `AXButton` elements
`取消` and `允許`. The user answered it. The original `connect`
returned code 5 while the request was open. The updated `connect` reports
code 6 in the offline test for the same prompt. The operator verified the
connection without repeating the selection or sending a message.

Before that, the engineer found these facts with separate Accessibility calls:

- Pressing `資料夾` can report a timeout but opens a menu. Its outer
  `新增資料夾…` item only wraps an inner one, which opens the picker.
- The picker is a normal window of Gemini's own process, with the identifier
  `open-panel` and the text `選擇 Gemini 要存取的資料夾`.
- The rows of `ListView` report full paths through the `AXURL` of their name
  field. `AXOpen` on that field opens the folder, although it reports error
  -25205. Setting `AXSelectedRows` selects a row.
- The location menu lists the parent folders before a separator.
- Posted keys did not reach the picker. The tool contains no keyboard code.

### Tested offline

37 tests cover `connect`. The folder checks use real temporary directories.
Gemini and the picker are fakes with the layout above.

| Area | Confirmed offline |
| --- | --- |
| Folder identity | Refuses a moved, copied, replaced or linked folder, a crafted name, open permissions, a later Git repository and old state files. No quota query or UI access happens |
| Contents | Refuses extra, changed, missing or linked files, also if they appear during navigation |
| Location | Refuses a folder outside `/private/tmp`, unusual names, and parent directories that others can write to |
| Window | Refuses anything but one blank Task Neon window without an attachment or open prompt. Accepts the app's helper window, which shows no model |
| Folder menu | Presses only the inner `新增資料夾…`. Refuses a missing, doubled or different item |
| Navigation | Works from `/private/tmp`, from any folder on the way, and from elsewhere through the location menu. Refuses a missing or doubled folder, a row without a path, a wrong destination, and a `tmp` that is only a recent folder |
| Path proof | Refuses no selection, a second selection, the parent and a neighbor |
| Late changes | Refuses if the selection, shown folder, mode, model, draft, quota or contents change before the press |
| Picker | Refuses one that is already open, not the main window, not Gemini's own or labelled differently. Cancels only a picker it recognized |
| Permission | Never answers a request, also when the select button is named Allow. A request after the selection gives code 6 and no retry. Once a person allows it, `send --dry-run` passes |
| One attempt | Saves the attempt first. An unknown outcome, including another dialog, gives code 5 and no retry |
| Dry run | Selects nothing, closes the picker and can be repeated |
| Doctor | Shows picker structure and counts, but no names or paths |

No gates were broken on purpose to test this version of `connect`.

### To check on the real app

Use a review of harmless files below `/private/tmp`, in a blank Task window:

1. Open the picker by hand and run `doctor`. Under `picker`, expect
   `recognized`, `main` and `locationPopup` to be true, and `rowsWithPath`
   to equal `rows`. `treeComplete` must be true, also for a long list.
   Cancel the picker.
2. Bring Gemini to the front and run `connect --dry-run`. Expect
   `pathProven`, a closed picker and no connected folder.
3. Repeat it after leaving the picker in another folder, to test the
   location menu.
4. Run `connect` once. If Gemini asks for permission, expect exit code 6.
   Check that the request names exactly the printed path, then decide
   yourself. Do not repeat `connect` after code 5 or 6.
5. If you allowed it, run `send --dry-run`, plus `--native-neon-trial` for a
   trial. It must find the connected folder.

The updated `connect` exit code 6 still needs a live test. The separate
`send` dry run returned code 6 while the permission request was open.

The creation record prevents mistakes, not tampering: another program of the
same user could forge it. A small race also remains between the last path
check and the press.

## Native Neon trial

Fourteen tests use fake windows with the live roles and labels above. They
confirm that:

- a normal `send` still refuses when no level is shown;
- a trial presses only Send and opens no menu;
- `High`, `Medium`, `Low`, `中`, `高`, unknown names and unclear controls
  are refused, also when one appears while the text is entered;
- mode, model, draft, folder, window, dialog, version and quota checks stay;
- each follow-up needs the flag again;
- a trial follow-up works without a mode selector, in English and zh-Hant,
  and is refused if any one signal is missing, wrong or contradicted;
- that layout is still refused for a first send, a normal send and a
  conversation whose earlier round was not a trial;
- output of `send`, `wait` and `status`, and failures, mark the trial and
  never say High;
- the flag cannot relabel a round that was already sent;
- an uncertain trial is not repeated;
- state files without the new field still open and can be sent.

A trial shows only whether the workflow works. It cannot show which thinking
level was used, or that it equals High.

## Other test coverage

| Area | Cases |
| --- | --- |
| Happy path | All commands, two rounds, English and zh-Hant |
| Settings | Wrong mode, model or level; level only in the model menu |
| Combined label | `Neon High`, `Neon 高`, conflicts, unknown words |
| No downgrade | `--thinking Low` rejected; edited state ignored |
| Follow-up input | New files, brief only, changed earlier files |
| Identity | Wrong bundle or signature; two matching windows |
| Version | 1.159.5, 1.159.5.1850 and 1.160.0 refused |
| Conversation | Folder or earlier round missing, old chat, other review |
| Blockers | No access, dialog, permission request, busy, unread tree |
| Draft | User text kept; edits and model changes after typing |
| Uncertain send | Error, silence, no repeat, evidence, person's word |
| Results | Partial, changing, old round, linked, empty, too large |
| Files | Secrets, links, Git parent, size limit, reviewer edits, lock |
| Privacy | Doctor presses nothing and hides chat text |

**Mutation checks:** gates were broken on purpose, then restored. These were
done before the combined label, follow-up and trial changes, and not repeated.

- UI gates: the check after typing, the block on repeated sends, the
  other-review check and the two equal reads. Five tests failed, covering
  all four. This was done before the quota gate was added.
- Quota gates: the exact comparison, the check just before Send and the
  closing of redirected reviews. Seven tests failed, covering all three.

## Not proven

1. **Permission prompts.** One request was seen live, after `connect`. The
   original `connect` left it alone and reported code 5. The new code 6
   from `connect` has only been tested offline. The separate `send` dry run
   returned code 6 on the real app.
2. **UI strings as shown.** Some are known from the live run, the resources
   or the brief. Others are guesses, including the English Stop and most
   permission buttons. If one of those is wrong, that state goes unnoticed.
3. **A thinking level in Task mode.** None was seen. Unless the app shows one
   elsewhere, a formal Neon High review is not possible in Task mode.
4. **Entering text reliably.** Both live sends worked. If the app ignores
   the text, the tool refuses. It has no keyboard or clipboard fallback.
5. **Folder isolation.** Both results appeared in the connected folder.
   The tool cannot enforce which other files the app may access.
6. **The signature check at run time.** `setup` got past it on the real app,
   since it stops on a wrong signature. No refusal has been seen live.
7. **The actual model.** Only the selectors are visible. A change made on the
   server cannot be detected.
8. **Uncertain sends.** Only offline tests covered `reconcile`.
9. **How agy marks a disabled quota.** The sample did not show this.
   `disabled: true` and `enabled: false` are recognized; another marker
   would go unnoticed if the fraction still looked valid.

The quota check prevents mistakes, not tampering. Someone who can replace
agy or rebuild this tool can defeat it.

A small race remains: the UI could change between the last check and the
press. The live driver compares the Send button again just before pressing.

## Manual validation

A person should do this with harmless files. Stop at the first surprise.

First run `route` and compare it with the weekly Gemini quota that agy shows.
Above 3% it must exit with code 9; steps 1 to 4 are still possible, but the
rest must wait until the quota is low. Do not use up quota just for this.
On code 10, check where agy is installed and that `agy usage --json` works.

1. If the app was updated, compare its version, identifier and Team ID with
   the values above.
2. Put one small text file in a new directory and run `prepare`. Check the
   `files` list.
3. Decide whether to grant Accessibility access. Open one new Task window.
4. Run `doctor`. Expect `signedByGoogle`, `treeComplete` and `knownVersion`
   to be true, mode `task` and the right model. If not, use `doctor --tree
   --labels` and correct `Vocabulary.swift` or `Screen.swift`.
5. Run `setup`, connect only the printed folder by hand, then run
   `send --dry-run`. Nothing should be typed. If no thinking level exists,
   both exit with code 4. To go on with a trial, add `--native-neon-trial`
   to every `send` from here on, and check `reviewType` in each output.
6. Check the refusals. Run `send --dry-run` with each of these: another
   model, another level, Chat mode, text in the message field, the folder
   disconnected. Each must exit with code 4. Restore the settings.
7. Run `send` once. Check that exactly one message appears. If the exit code
   is 5, do not send again; see the README.
8. Run `wait`. Answer any permission request yourself. Compare the result
   with the file and check `selectorsAfterSend`.
9. Run `followup` without `--source`. With another chat open,
   `send` must refuse. Return to the right conversation and send again.
10. Run `release` if the review uses the workspace, then delete the review
    directory. Revoke the access if it is not needed.
