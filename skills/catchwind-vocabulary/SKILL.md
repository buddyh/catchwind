---
name: catchwind-vocabulary
description: Maintain the custom vocabulary of Catchwind, the macOS dictation app, so names, products and jargon come out spelled right. Use this whenever the user says dictation (or Catchwind) keeps getting a word wrong, asks to add, fix, list or remove dictation words, wants common names or project terms added to their dictation, or pastes dictated text with obvious misspellings of names and asks to stop it happening again, even if they don't say "vocabulary".
---

# Catchwind vocabulary

Catchwind transcribes speech on the Mac, then replaces misheard forms with the
user's spelling. You maintain that list with the app's own command. It keeps the
user's comments, refuses entries that can't work, and applies to the next dictation
without a restart.

## The command

It is inside the app. Find it once per session:

```sh
# The app updates this link when it starts. Older versions keep it in "Dictation Radar".
CW="$(readlink "$HOME/Library/Application Support/Catchwind/catchwind" || readlink "$HOME/Library/Application Support/Dictation Radar/catchwind")"
[ -x "$CW" ] || CW=/Applications/Catchwind.app/Contents/MacOS/DictationRadar
[ -x "$CW" ] || CW="$(ps -axo comm= | grep '/Catchwind.app/Contents/MacOS/DictationRadar$' | head -1)"
for id in com.buddyh.catchwind com.buddyh.dictation-radar; do # the new ID, then the old one
  [ -x "$CW" ] || CW="$(mdfind "kMDItemCFBundleIdentifier == $id" | head -1)/Contents/MacOS/DictationRadar"
done
if /usr/bin/grep -aq "vocab <command>" "$CW"; then "$CW" vocab; echo "$CW"; else echo "This Catchwind has no vocab command. Update it first."; fi
```

Keep the `grep` check, and always pass `vocab` first. An older version, or a call
without `vocab`, starts a second copy of the app instead. If your shell forgets
variables between calls, use the printed path in place of `$CW`.

The word list is in `~/Library/Application Support/Catchwind`, or in `Dictation Radar`
beside it for older versions. `vocab path` prints which. If a sandbox
refuses the write, ask the user to approve that one command. Don't look for
another way in, such as System Settings or controlling the screen.

| Command | Does |
|---|---|
| `"$CW" vocab list` | Every word and the forms it replaces |
| `"$CW" vocab add QuickTime "quick time" quicktyme` | Adds a word, or more forms to a word |
| `"$CW" vocab remove QuickTime` | Removes a word |
| `"$CW" vocab test "open quick time"` | Shows how a dictation would be corrected |
| `"$CW" vocab check` | Lists lines the app can't use |
| `"$CW" vocab path` | The file: `Word: form, form`, `#` for comments |

## How matching works

- Forms match whole words, in any case. A space also matches a hyphen.
- The longest form wins. There are no wildcards.
- Once a word has forms, only those forms change. To fix capitals too, add the
  lowercase word as a form: `vocab add Riley riley rylie`.
- A word with no forms only gets its capitals corrected.

## Choosing good entries

The hard part is the misheard forms. The replacement runs on everything the user
dictates, so a wrong form damages ordinary sentences and they may not notice.

- Prefer forms the user reports or that you can see in dictated text. When you must
  guess, use what the word sounds like: split words (`catch wind`), doubled or
  dropped letters, ph/f, c/k, ie/y.
- Leave out forms that are normal words or phrases on their own, such as `will`,
  `mark` or `live`. For a phrase like `quick time`, ask yourself whether the user would
  ever mean it literally. If so, tell them about the tradeoff.
- The same goes for a word with no forms. Adding `Parakeet` turns every "parakeet"
  into "Parakeet".
- If capitals matter, list the lowercase word as a form too.
- Two to four forms per word is plenty.

## Steps

1. Run `vocab list` so you extend words instead of duplicating them.
2. Add the words. For a large batch, show the user the list first, because undoing
   many entries is tedious.
3. Run `vocab check`, then `vocab test` with a sentence that has the misheard forms
   and one ordinary sentence that must not change.
4. Tell the user what you added.

## Finding words to add

When asked to add "things I commonly say", look first at sources in the current
work: project and repository names, people, products, and jargon in the docs.

Past dictations are in `history.json` beside the vocabulary file. They are private
and can hold anything the user has said to any app. Read that file only when the
user asks you to look at their dictation history, and report the words you found,
not the transcripts.
