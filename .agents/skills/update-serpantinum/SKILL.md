---
name: update-serpantinum
description: Update the serpantinum desktop shell (Quickshell top bar, lock screen, launcher) to a newer upstream rev, audit every local patch against it, and brief the user on what changed. Use when the user asks to update, bump or upgrade serpantinum, or to review its new features.
---

# Update serpantinum

Serpantinum is a flake input (`ilyamiro/serpantinum`) that we patch heavily. An update is three jobs: bump the lock, **audit** our patches against the new upstream, then brief the user. The patches are fixed *before* the briefing; feature settings are changed only *after* the user picks.

Background worth reading when a patch needs real work:
- `.claude/rules/overlays.md`: which form an edit takes (`--replace-fail` vs `.patch` vs authored file) and how to regenerate a patch.
- `docs/serpantinum-patch-architecture.md`: why each patch exists and which could become config.

## 1. Bump and fetch both trees

```sh
old=$(jq -r .nodes.serpantinum.locked.rev flake.lock)
nix flake update serpantinum
new=$(jq -r .nodes.serpantinum.locked.rev flake.lock)
src() { nix flake prefetch --json "github:ilyamiro/serpantinum/$1" | jq -r .storePath; }
old_src=$(src "$old"); new_src=$(src "$new")
```

Use `nix flake prefetch`, not `builtins.getFlake (toString ./.)`: the path form chokes on the socket in `.codegraph/`. Done when `$old_src` and `$new_src` are two store paths and `$old` ≠ `$new`. `master` runs ahead of release tags, so when the two `version.txt` files match, read the commits instead: `gh api repos/ilyamiro/serpantinum/compare/$old...$new --jq '.commits[].commit.message'` (the API returns at most 250 commits).

## 2. Read what changed

From the two trees:
- `CHANGELOG.md`: every section between the two versions.
- `config/serpantinum/settings.json` and `nix/hm-module.nix`: new or renamed keys. These are the features we can turn on; our values live in `users/hailst0rm/homeManagerModules/hyprland/serpantinum.nix`.
- `diff -rq $old_src/src $new_src/src`: files moved, renamed or deleted, which predicts which patches break.
- `nix/nixos-module.nix`, `nix/package.nix` and `flake.nix`: new `mkDefault` services, dropped dependencies and new inputs. 2.7 quietly enabled its own file manager over Strata and replaced cliphist; check what our config (`hosts/default.nix`, `nixosModules/desktop/hyprland.nix`, the HM module) still wires to the old behaviour.

## 3. Audit every patch

Triage first on a clean copy of `$new_src`: dry-run each patch in list order (`patch --dry-run -p1`, then apply only those that pass, so a failed patch leaves no half-applied hunks), and count every `--replace-fail` target in the patched tree. A count of 0 means broken; a count above 1 means it now rewrites more than intended. On a large jump, split the broken items into groups that touch disjoint files and port each group separately.

The patch surface lives in two places; cover all of it:
- `overlays/serpantinum.nix`: the `patches` list, every `substituteInPlace` in `postPatch`, the `install -D` authored files, the `postInstall` logo and the `postFixup` PATH wrap.
- `users/hailst0rm/homeManagerModules/hyprland/serpantinum.nix`: patches `0038`/`0039` and `YubiKeyToast.qml`, applied there conditionally.

For each one, decide one verdict against `$new_src`, and act on it:

| Verdict | When | Action |
| --- | --- | --- |
| drop | upstream fixed the bug, or our feature is now native | remove the patch and its list entry |
| config | upstream added a setting that does the same | remove the patch, set the key in the HM module |
| rebase | still needed, but no longer applies | regenerate per `.claude/rules/overlays.md` |
| keep | still needed and applies | nothing |
| new | an upstream change undoes one of our customisations (palette, glyph, layout) or reintroduces a bug we fixed | add a patch or `--replace-fail` |

Check the comment above each patch for its *why*: that is what you test against the changelog and the new source.

Build the fully patched package, nothing larger:

```sh
git add -N patches/   # the flake only sees tracked files; new patches stay invisible otherwise
nix build .#nixosConfigurations.$(hostname).config.home-manager.users.hailst0rm.programs.serpantinum.package
```

Then smoke-run the built shell, since the build never loads the QML: `timeout 15 $out/bin/serpantinumd start > /tmp/smoke.log 2>&1; pkill -f $(basename $out)`. The log must show `Configuration Loaded` and no `ERROR`/`caused by` lines. A type error anywhere (e.g. an upstream file dropping an import our patch relies on) stops the whole bar from appearing. A QML linter run without import paths misses these.

Done when that build succeeds and every patch, substitution and authored file has a verdict. A green build and smoke run prove the shell loads, not that every widget behaves: `0038` only applies on hosts whose lock screen is serpantinum. In the briefing, tell the user to check the bar, lock screen and touched widgets after `nh os switch`.

## 4. Brief the user

Open with the version jump (old → new). Then:

1. **What's new that matters**: a short TL;DR of the changelog: new features, visual changes, notable fixes. Skip translation, refactor and internal entries.
2. **Features you can enable**: a table of each new setting, what it does, and a recommendation (enable / skip / your call) with one line of reasoning.
3. **Patch audit**: a table of every patch with its verdict and one line of why. List what was dropped, rebased and added; keep the "keep" rows short.

Ask which features to enable, then set them in the HM module. Commit only when the user asks.
