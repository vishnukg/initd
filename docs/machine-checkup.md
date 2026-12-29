# Machine checkup

Checks to run once on each machine after pulling the 2026-12-29 cleanup. Ask
Claude there to "follow docs/machine-checkup.md", or run them by hand.

| Machine | Old mise paths | `sup` and `./test.sh` |
|---|---|---|
| Personal Mac | Clean 2026-12-29 | Tests pass 2026-12-29 |
| Work Mac | Not checked | Not checked |
| Fedora laptop | Not checked | Not checked |
| Ubuntu VM | Not checked | Not checked |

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
password, so in Claude Code the user runs it as `! sup`.

This matters most on the **Fedora laptop**: the GitHub CLI's dnf repo is now a
file in `config.linux.toml` instead of a step in `linux/hooks.sh`, and that has not
run on a real Fedora yet. Check that dnf still reads it:

```bash
dnf repo list --enabled | grep gh-cli           # expect one line
```
