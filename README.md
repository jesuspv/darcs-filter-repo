# darcs-filter-repo - Git Filter-Repo Mimic for Darcs

Rewrite the whole history of a [darcs](https://darcs.net) repo through a filter, like
[`git filter-repo`](https://github.com/newren/git-filter-repo): keep some paths, erase
others, move them, or replace text.

```bash
# erase files from the history, even if deleted long ago
darcs-filter-repo --path etc/secrets.yaml --path huge.iso --invert-paths REPO

# erase a password that is inside the code: rules.txt holds "hunter2==>REDACTED"
darcs-filter-repo --replace-text rules.txt REPO

# lib/ becomes its own repo, with its history
darcs clone REPO lib-repo
darcs-filter-repo --subdirectory-filter lib lib-repo   # or --path lib, to keep it in lib/
cd REPO && rm -r lib && darcs record --all -m "Remove lib, now in its own repo" lib
```

- **The history stays real**: names, authors, dates, comments, order, tags, moves,
  token replaces and `--ask-deps` dependencies are kept.
- **Only darcs commands** build the new history: `record --pipe`, `move`, `tag`...
- **Checked before REPO changes**: the files after every patch, not only the last one, are
  compared with the original's, filtered. The original is kept as a backup.

From `darcs-filter-repo --help`:

```
darcs-filter-repo - git filter-repo mimic for darcs

Usage:
  darcs-filter-repo [--path PATH]... [--invert-paths] [--path-rename OLD:NEW]...
                    [--subdirectory-filter DIR] [--replace-text FILE]
                    [--replace-message FILE] [-y|--yes] REPO
  darcs-filter-repo --help

Rewrites the whole history of REPO through a filter: every patch is replayed, oldest first,
into a new repo, with only the changes that pass. Names, authors, dates, comments, order,
tags, moves and explicit dependencies are kept. A patch left with no change is dropped.

Options:
  --path PATH          keep only PATH, a file or directory at any depth, there today or only
                       in the history. Repeat it for more. A PATH is a name: a file renamed
                       to or from it is only kept while it has that name.
  --invert-paths       keep everything but the PATHs
  --path-rename OLD:NEW
                       put what is at OLD, a file or directory, at NEW. An empty OLD or NEW
                       is the root. The first rule that matches a path is used. --path goes
                       before it: it takes the names that REPO has.
  --subdirectory-filter DIR
                       keep only DIR and make it the root: --path DIR --path-rename DIR:
  --replace-text FILE  replace text in the files' contents. One rule per line, applied in
                       order: OLD==>NEW, or OLD alone to put ***REMOVED***. OLD is literal,
                       or a Python regex after "regex:", with \1 groups in NEW. Binary files
                       are left as they are.
  --replace-message FILE
                       the same, in the names and comments of patches and tags
  -y, --yes            rewrite REPO without asking
  -h, --help           show this help

The first patch the filter changes and all those after it get new hashes, so the other clones
of REPO must be replaced: pushing from one would bring the old history back.

The new history is built and compared with the filtered original, patch by patch, in a temporary
directory (TMPDIR, kept if the run fails). REPO changes only at the end, after asking. The
original is left in REPO.bak-DATE, and the old -> new hashes in REPO/_darcs/filter-repo/rehashed.tsv.
```

## Do you need it?

If the patches that touch `lib` touch nothing else, darcs alone can take them out,
and they stay the same patches: both repos can go on exchanging them.

```bash
darcs init lib-repo && cd lib-repo
darcs pull --all --matches 'touch ^lib/' REPO
```

A patch that also touches something else comes whole, with all it depends on. This
tool is for that case, as it keeps only a part of each patch. That makes it another
patch, with another hash.

## After erasing a secret

These still hold it: `REPO.bak-DATE`, the other clones, the darcs caches
(`~/.cache/darcs`) and any snapshot or build made from the repo. And do not push from an
old clone: that brings the secret back. Change the secret if anybody could have read it.

## How it works

1. **Read** the history once, with `darcs log -v --machine-readable`, and replay it in
   memory. If the result is not REPO's files, stop: something was read wrong.
2. **Find the first patch the filter changes.** Those before it are cloned as they are,
   hashes included.
3. **Replay the rest** in the new repo: make the patch's moves, replaces and preferences
   with darcs's own commands, write the files as the filtered original has them, and
   record with the original's name, author, date and comment. Tags are made again with
   `darcs tag --pipe`.
4. **Check**: read the new history in the same way, and compare the files after every
   patch and its metadata with the original's, filtered. Run `darcs check`.
5. **Change REPO**, after asking: copy it to `REPO.bak-DATE` and swap `_darcs`,
   keeping its `prefs` (remotes, hooks). Untracked files stay.

## Limits

- REPO must have no unrecorded changes.
- Patches in conflict (`conflictor` or `merger` in `darcs log -v`) are not supported.
  Duplicates are: the change had already been made, so there is nothing to replay.
- A tag must hold every patch before it in the log.
- Hunks are found again by `darcs record`: the files are the same, but a change may be
  split into hunks in another way.
- No rule touches binary files, authors or file names. The run warns if one still matches
  something in the new history.
- When `--path-rename` joins or splits directories, a move of the history may come out as
  files removed and added.

## Compared with git filter-repo

| Change | `git filter-repo` | Here |
|---|---|---|
| Keep or erase paths | `--path`, `--invert-paths` | yes |
| Move paths, or make a directory the root | `--path-rename`, `--subdirectory-filter` | yes, by whole path components |
| Put all in a subdirectory | `--to-subdirectory-filter` | `--path-rename :DIR` |
| Replace text in files | `--replace-text` | yes, without `glob:` rules |
| Replace text in messages | `--replace-message` | yes, without `glob:` rules |
| Choose paths by pattern, or from a file | `--path-glob`, `--path-regex`, `--paths-from-file` | not yet |
| Change authors | `--mailmap` | not yet |
| Rename tags | `--tag-rename` | not yet (`--replace-message` can) |
| Erase big files | `--strip-blobs-bigger-than` | not yet |
| Report what is in the history | `--analyze` | not yet |
| Python code as a filter | `--*-callback` | not yet |
| Choose branches | `--refs` | does not apply: a darcs branch is a repo |

Kept here, and unknown to git: moves, token replaces and explicit dependencies.

## Coming from darcs-spinoff

This repo was `darcs-spinoff`, which this command replaces. Its last version is at commit
[`289f050`](https://github.com/jesuspv/darcs-filter-repo/tree/289f050).

| `darcs-spinoff` | Now |
|---|---|
| `darcs-spinoff REPO DEST PATH` | `darcs clone REPO DEST`, `darcs-filter-repo --path PATH DEST`, then remove PATH in REPO and record it |
| `darcs-spinoff --prune REPO /dev/null PATH` | `darcs-filter-repo --path PATH --invert-paths REPO` |
| `darcs-spinoff --prune REPO DEST PATH` | clone and filter DEST as above, then `darcs-filter-repo --path PATH --invert-paths REPO` |

Unlike `darcs-spinoff`, DEST keeps REPO's tags.

# Tests

`./test.sh` runs the script on toy repos in a temporary directory.

# Installation

I would encourage you to install the command with
[`nix`](https://nixos.org/download/), and nix flakes in particular. In this way,
you can run it with `nix run github:jesuspv/darcs-filter-repo` or use [Home
Manager](https://github.com/nix-community/home-manager) nixpkgs overlays to have
it installed in your home, for instance.

Otherwise, copy the self-contained script `darcs-filter-repo` to some directory in
your `$PATH` and confirm you have `coreutils`, `darcs` and `python3` installed
before running.
