# Unifideck refuses to launch games on hosts with Python 3.15: `DependencyMissingError: No Python 3.10+ interpreter found on system`

## Summary

On a system where the only available interpreter is `/usr/bin/python3` = **Python 3.15.2**, the launcher fails before Proton/umu is ever started:

```
unifideck.launcher.types.errors.DependencyMissingError: No Python 3.10+ interpreter found on system
```

`find_python_3_10_plus()` (`py_modules/unifideck/launcher/proton/infrastructure/selector.py`) does reach `/usr/bin/python3` in `PYTHON_CANDIDATES`, but then rejects it because `ACCEPTED_VERSIONS` is an **exact-match** allowlist that stops at `3.14`. Any interpreter newer than 3.14 is therefore unusable, even though the function's contract (and its name) is "3.10+".

This also breaks the install-time prefix warm-up (`[DownloadWorker] prefix warmup failed ...`), so a freshly installed game has no working prefix until the selector is patched.

## Environment

| | |
|---|---|
| Plugin | `unifideck-decky` **0.8.0** |
| OS | Bazzite **45.20261123.1 (Kinoite)**, kernel `7.3.5-ogc2.1.fc45.x86_64` (Fedora 45 based, Steam Game Mode) |
| Python | `/usr/bin/python3` → **3.15.2**; `/usr/bin/python3.10` … `/usr/bin/python3.14` **do not exist** |
| Proton | GE-Proton11-15 (selected from the Unifideck cache) |
| Store | Epic (`epic:253cd6fdf0404daaa451a8520c85910e`, game installed under `~/Games/…`) |

## Steps to reproduce

1. Have a host that ships **Python ≥ 3.15** as `/usr/bin/python3` and no versioned `python3.1x` binaries (current Fedora/Bazzite stable does this).
2. Install any Windows game through Unifideck.
3. Launch it from Steam.

## Expected

The game starts (Proton prefix is warmed up / created, umu launches the executable).

## Actual

Nothing starts. Logs:

`~/.local/share/unifideck/launches/<id>.log`:

```
Traceback (most recent call last):
  File ".../plugins/Unifideck/py_modules/unifideck/services/launcher/helpers.py", line 293, in prepare_windows_plan
    python_bin = find_python_3_10_plus()
  File ".../plugins/Unifideck/py_modules/unifideck/launcher/proton/infrastructure/selector.py", line 56, in find_python_3_10_plus
    raise DependencyMissingError(
unifideck.launcher.types.errors.DependencyMissingError: No Python 3.10+ interpreter found on system
```

Plugin log (`~/homebrew/logs/Unifideck/*.log`), during install:

```
[DownloadWorker] completed install
[SyncService] flipped installed=True
[ShortcutService] mark_installed ...
[DownloadWorker] prefix warmup failed for epic:253cd6fdf0404daaa451a8520c85910e
   → unifideck.launcher.types.errors.DependencyMissingError: No Python 3.10+ interpreter found on system
```

## Root cause

`py_modules/unifideck/launcher/proton/infrastructure/selector.py` — `PYTHON_CANDIDATES` at line 25, `ACCEPTED_VERSIONS` at line 33, the membership test at line 53, the `raise` at line 56:

```python
PYTHON_CANDIDATES: list[str] = [
    "/usr/bin/python3.14",
    "/usr/bin/python3.13",
    "/usr/bin/python3.12",
    "/usr/bin/python3.11",
    "/usr/bin/python3.10",
    "/usr/bin/python3",        # ← exists, but reports 3.15.2
]
ACCEPTED_VERSIONS = {"3.10", "3.11", "3.12", "3.13", "3.14"}
```

```python
        ver = out.decode().strip()      # probe: python -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")'
        if ver in ACCEPTED_VERSIONS:          # ← exact match: "3.15" is rejected
            logger.info("[launcher.proton] python selected: %s (%s)", candidate, ver)
            return path
    raise DependencyMissingError("No Python 3.10+ interpreter found on system")
```

So the fallback entry `/usr/bin/python3` is probed and reports `3.15.2`, which is a *valid* 3.10+ interpreter, but the membership test fails and the loop ends in the exception.

## Suggested fix

Compare the parsed version instead of doing an exact-match, e.g.:

```diff
-        if ver in ACCEPTED_VERSIONS:
+        try:
+            major, minor = (int(x) for x in ver.split(".")[:2])
+        except ValueError:
+            major, minor = 0, 0
+        if ver in ACCEPTED_VERSIONS or (major, minor) >= (3, 10):
             logger.info("[launcher.proton] python selected: %s (%s)", candidate, ver)
             return path
```

Two related things worth updating at the same time:

1. `PYTHON_CANDIDATES` has no `/usr/bin/python3.15` entry — harmless today because of the `/usr/bin/python3` fallback, but it will matter once a host ships both `python3.14` and `python3.15`.
2. Per the comment at the top of `selector.py`, `ACCEPTED_VERSIONS` is kept in sync with `LAUNCHER_PYTHON_VERSIONS` in `build-plugin.sh` "so a backend is shipped for every host Python we accept". If 3.15+ is now accepted generically, the shipped `cryptography` backend set (and `bin/unifideck-launcher`'s shebang handling) should cover those versions too, otherwise accepting 3.15 may just move the failure to the next import.

A stricter alternative (if 3.15 must stay unsupported for now): the exception already carries `context={"tried": PYTHON_CANDIDATES}`, but it does not say *which version* was found. Adding it — e.g. `No Python 3.10+ interpreter found on system (found: 3.15.2)` — would let users tell a whitelist problem apart from a genuinely missing interpreter.

## Workaround (verified)

Patching the membership test as shown above makes launches work immediately, no plugin reinstall needed:

```
[launcher.proton] python selected: /usr/bin/python3 (3.15)
selected cached latest GE-Proton: GE-Proton11-15
plan ready: store=epic umu_store=egs prefix=~/.local/share/unifideck/prefixes/253cd6fdf0404daaa451a8520c85910e
```

The game then boots through umu-run → GE-Proton11-15 → pressure-vessel as expected. Note that this patch lives in the installed plugin tree and is lost on plugin upgrade.

## Additional context

- Nothing about the game, the store, or the Proton build is special here — this is purely the interpreter allowlist. The same failure reproduces on any game/store as soon as the host Python is ≥ 3.15.
- Fedora 45 / current Bazzite stable ships Python 3.15 as the system interpreter, so this likely affects a growing share of users.
