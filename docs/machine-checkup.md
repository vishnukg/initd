# Machine checkup

Checks to run once on each machine after pulling the 2026-12-29 cleanup. Ask
Claude there to "follow docs/machine-checkup.md", or run them by hand.

| Machine | Old mise paths | `sup` and `./test.sh` |
|---|---|---|
| Personal Mac | Clean 2026-12-29 | Tests pass 2026-12-29 |
| Work Mac | Not checked | Not checked |
| Fedora laptop | Clean 2026-12-29 | Both pass 2026-12-29 |
| Ubuntu VM | Clean 2026-12-29 | Both pass 2026-12-29 |

Afterwards, update the machine's row, commit to `main` and push. This repo is
public: no email addresses, hostnames or files from the machine. When every row is
done, delete this file and its mentions in `CLAUDE.md` and `README.md`.

## 1. Old mise paths

An older `config.fish` saved some mise install directories in the universal
`fish_user_paths`, which outlives the config. They send tools like `zoxide`
through a mise shim and make Fish start more slowly. The config used to hide them
and no longer does. In Fish, no output means there is nothing to fix:

```fish
set -eg fish_user_paths   # look past this session's copy at the saved one
string match -- '*/mise/installs/*' $fish_user_paths
```

If it prints something, remove those entries in the same shell, then open a new
one:

```fish
set -U fish_user_paths (string match -v -- '*/mise/installs/*' $fish_user_paths)
```

`set -U | grep` is not a reliable check: `set` shortens long values.

## 2. Update and test

Run `sup`, then `./test.sh` (`./test.sh vm` on the VM). `sup` can ask for a
password, so the user runs it in a normal Fish window. `! sup` in Claude Code may
not find it: `sup` is a Fish function, and `!` can run in bash.

On **Fedora**, the GitHub CLI's dnf repo is now a file in `config.linux.toml`
instead of a step in `linux/hooks.sh`. The laptop already had an identical file, so
`sup` left it alone: creating it is still untested until a fresh Fedora install.
Check there that dnf reads it:

```bash
dnf repo list --enabled | grep gh-cli           # expect one line
```
