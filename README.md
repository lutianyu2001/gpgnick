# gpgnick

<p align="right">
    <strong>English</strong> | <a href="./README/README_CN.md">中文</a>
</p>

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](https://opensource.org/licenses/Apache-2.0)

A lightweight shell tool that gives GnuPG keys and subkeys nicknames and notes, and a `gpg` wrapper that takes `%NICK` wherever gpg takes a key.

```bash
gpg -r %backup -e notes.txt
gpg -u %work --clearsign msg.txt
gpg --edit-key %backup
```

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Prerequisites](#prerequisites)
- [Installation](#installation)
- [Usage](#usage)
- [The Nicknames File](#the-nicknames-file)
- [Environment Variables](#environment-variables)
- [Testing](#testing)
- [Compatibility](#compatibility)
- [Disclaimer](#disclaimer)
- [License](#license)
- [Author](#author)

## Overview

gpgnick is one script with two roles:

- Run as `gpgnick` (or `gpg --nick`, `gpg --nickname`), it is a terminal editor and a set of commands for the nicknames and notes.
- Run as `gpg` or `gpg2` (a symbolic link of that name placed ahead of the real gpg on `PATH` by `gpgnick install`), it is a wrapper: each `%NICK` argument becomes the ID of the key it names, and everything is handed to the real gpg.

The editor at 93 columns, the narrowest that keeps each key on one line. A note too long for its column ends in `…`,
and the details under the list show it on up to three lines:

```text
gpgnick  /home/alice/.local/share/gpgnick/nicks.gpg
┌───────────────────────────────────────────────────────────────────────────────────────────┐
│   Type  Algorithm Key ID            Expires     Usage  Nickname       Note                │
│ Secret keys (2)                                                                           │
│   sec   ed25519   9FF99B54CC15699D  2028-12-18  [C]                                       │
│           F2B16CC02EE6E1E8ED84FCA39FF99B54CC15699D                                        │
│           uid  [ultimate] Alice Example <alice@example.org>                               │
│     ssb ed25519   100496AD0AC86C27  2028-12-18  [S]                                       │
│     ssb cv25519   BDBB5C54CB4C3C75  2028-12-18  [E]    %backup        offline backups     │
│ » sec   ed25519   0186074BBF486E06  2028-12-18  [SC]   %work          signs commits on t… │
│           46921B3DDB869A9211E5F2090186074BBF486E06                                        │
│           uid  [ultimate] Alice Example (laptop) <alice@example.org>                      │
│     ssb cv25519   DCD444563CBA0E7D  never       [E]                                       │
│ Public keys only (1)                                                                      │
│   pub   ed25519   869331DCD59AA844  2028-12-18  [SC]   %bob           reviews releases    │
│           DC85C25AF218108D44B37967869331DCD59AA844                                        │
│           uid  [unknown] Bob Example <bob@example.org>                                    │
│     sub cv25519   F43291221CD06144  never       [E]                                       │
└───────────────────────────────────────────────────────────────────────────────────────────┘
┌───────────────────────────────────────────────────────────────────────────────────────────┐
│ 46921B3DDB869A9211E5F2090186074BBF486E06  Alice Example (laptop) <alice@example.org>      │
│ note: signs commits on the work laptop and the build machine; kept on a hardware token in │
│ the office drawer; renewed every second December before it expires, after which the new   │
│ expiry goes to keys.openpgp.org and the release team gets the new fingerprint; its revoc… │
└───────────────────────────────────────────────────────────────────────────────────────────┘
  Up/Down move   Left nickname   Right note   Enter save and quit   Esc quit without saving
```

The nicknames live in one file, signed with a key you choose, so that only its owner can have written it. A file that is not signed by its key is not used to replace `%NICK`.

## Features

- **Nicknames and notes**: for primary keys and for single subkeys (a subkey's ID gets gpg's trailing `!`).
- **Terminal editor**: lists secret keys first, then keys of which only the public part is here; edit notes and nicknames in place.
- **Transparent wrapper**: `%NICK`, `--option=%NICK`, `-r%NICK`, `-u%NICK` and `-R%NICK` are replaced, up to an argument `--`; a command with nothing to replace goes straight to the real gpg from a POSIX `sh` stage, so programs that run gpg (git, pass, ...) pay only for starting `sh`.
- **Signed file**: the nicknames file is signed with its key and, by default, encrypted to it; a plain-text, signed file is also possible.
- **A key just for gpgnick**: on first use it can make a key only for signing and encrypting the nicknames file. That key is hidden from gpgnick's own list and editor (see [The Nicknames File](#the-nicknames-file)).
- **Shared across machines**: lines for keys this keyring does not have are kept as they are.

## Prerequisites

- GnuPG (`gpg`)
- bash ≥4.2 (on macOS, whose `/bin/bash` is 3.2, point `GPGNICK_BASH` to a newer one)
- A POSIX `sh`
- For the tests only: util-linux `script`

## Installation

### From the Repository (Recommended)

1. Clone the repository:

   ```bash
   git clone https://github.com/lutianyu2001/gpgnick.git
   cd gpgnick
   ```

2. Install it. This copies gpgnick to `~/.local/bin`, makes `~/.local/share/gpgnick/bin/gpg` a link to that copy, and puts the link's directory first on `PATH` through a block in `~/.bashrc` (macOS: `~/.bash_profile`), `~/.zshrc` and `~/.config/fish/conf.d/gpgnick.fish`:

   ```bash
   bin/gpgnick install --dry-run   # see what it would do
   bin/gpgnick install
   ```

   On a terminal, when no key has been chosen for the nicknames file yet, it asks for one: an existing key that can sign and encrypt, or a new one just for gpgnick (recommended). gpg asks for the new key's passphrase on the terminal.

3. Open a new shell and check that `gpg` on `PATH` is the wrapper:

   ```bash
   gpgnick status
   ```

Run `gpgnick install` again to update the copy. `gpgnick uninstall` removes the copy, the link and the shell blocks; the nicknames file stays, and a key made for gpgnick is moved out of the keyring into `~/gpgnick-key-<KEYID>.asc`, with the nicknames left in plain text, signed with it.

## Usage

```
gpgnick [edit]
gpgnick list
gpgnick set KEY [--nick NICK] [--note NOTE]
gpgnick resolve NICK
gpgnick key [KEY] [--plain | --encrypt]
gpgnick merge [--interactive | --no-interactive] [-o OUT] BASE OURS THEIRS [PATH]
gpgnick show FILE
gpgnick install [bash] [zsh] [fish] [--bin-dir DIR] [--link-dir DIR] [--no-rc] [--dry-run]
gpgnick uninstall [bash] [zsh] [fish] [--bin-dir DIR] [--link-dir DIR] [--no-rc] [--dry-run]
gpgnick status
gpgnick version | help
```

| Command | Description |
|---------|-------------|
| `edit` (default) | List the keys and subkeys and edit them (also `gpg --nick`, `gpg --nickname`) |
| `list` | Print the same list, and the file's lines for keys this keyring does not have |
| `set` | Set a key's nickname or note; an empty one clears it. `KEY`: a fingerprint, a long key ID or `%NICK` |
| `resolve` | Print the ID `%NICK` stands for: a fingerprint, with `!` for a subkey |
| `key` | Choose the key the file is signed with, and whether it is encrypted to it (`nicks.gpg`) or kept in plain text (`--plain`: `nicks.txt`) |
| `merge` | Put together two versions of the nicknames file that were both changed from a common one, for Git (see [Syncing with Git](#syncing-with-git)) |
| `show` | Print the text a nicknames file holds, for `git diff` |
| `install` | Install the copy, the `gpg` link and the shell blocks (see [Installation](#installation)) |
| `uninstall` | Remove them; the nicknames file stays |
| `status` | Which gpg is the real one, whether `gpg` on `PATH` is the wrapper, the file and its key |

Keys in the editor:

| Key | Action |
|-----|--------|
| `Up` / `Down` (or `k` / `j`), `PgUp` / `PgDn`, `Home` / `End` | Move |
| `Left` | Edit the nickname |
| `Right` | Edit the note |
| `Enter` | Save and quit (in a field: keep it) |
| `Esc` | Quit without saving (in a field: leave it as it was; `Ctrl-C` too) |

With the wrapper on `PATH`:

```bash
gpg -r %backup -e notes.txt
gpg --local-user=%work --clearsign msg.txt
gpg --edit-key %backup
```

Note: an argument after `--` is never replaced; write `./%name` for a file of that name before it. A nickname no key has is passed to gpg as it is.

## The Nicknames File

The file is `~/.local/share/gpgnick/nicks.gpg` (or `$GPGNICK_FILE`), encrypted to its key, or, when you choose so, `nicks.txt` beside it, in plain text. Either way it is signed with its key. Its text holds a `# key: <FINGERPRINT>` line and one line a key:

```
ID,NICK,NOTE
```

| Field | Meaning |
|-------|---------|
| `ID` | The key's fingerprint, with a trailing `!` for a subkey |
| `NICK` | Letters, digits, `.`, `_`, `-`, starting with a letter or a digit, at most 64, not `self`; may be empty |
| `NOTE` | Free text, commas allowed; may be empty |

**The key gpgnick makes for itself is hidden.** A key made by gpgnick only to sign and encrypt the nicknames file (its user ID starts with `gpgnick nicknames (`) is gpgnick's own, not one to give a nickname, so `gpgnick list` and the editor do not show it. To see it, use gpg itself:

```bash
gpg --list-secret-keys
```

`gpgnick status` prints the fingerprint of the file's key. Keep that key safe: without it the encrypted file can never be read again (`gpg --export-secret-keys` makes a copy).

### Syncing with Git

An encrypted file is one blob, which Git cannot merge when two machines each changed it. Let Git hand the file to gpgnick instead: `gpgnick merge` puts two versions together entry by entry, and `gpgnick show` prints a file's text, so that `git diff` can show a change line by line. In `.gitattributes`, the path of the file in the repository:

```
path/to/nicks.gpg merge=gpgnick diff=gpgnick
```

and in the Git configuration (`~/.gitconfig`, or the repository's own), with `gpgnick` on the `PATH` Git runs with, or its full path:

```
[merge "gpgnick"]
    name = gpgnick nicknames file
    driver = gpgnick merge %O %A %B %P
[diff "gpgnick"]
    textconv = gpgnick show
[mergetool "gpgnick"]
    cmd = gpgnick merge --interactive -o "$MERGED" "$BASE" "$LOCAL" "$REMOTE"
    trustExitCode = true
```

How `gpgnick merge` decides:

- Both versions, and the common ancestor when it is not empty, must each be signed by their own key, one whose secret part is in this keyring, or nothing is merged.
- Each key or subkey is merged on its own, nickname and note together: when both sides have the same, or only one side changed it, the change goes in (deleting one is a change). The same key changed differently on both sides, a nickname that the merged file would give to two keys, or a different file key on each side, is a conflict.
- In a terminal, every conflict is asked about, one at a time: take one side's value, type a new one, or give up. The two sides are only called A and B, because Git swaps them during `git pull --rebase`. Or choose to decide them all in your editor: the merged file as text, each conflict between Git's markers (`<<<<<<< A`, `||||||| common ancestor`, `=======`, `>>>>>>> B`), to resolve by keeping the lines you want and deleting the markers; gpgnick checks what you saved, and asks again when it cannot be used. The editor is the one Git would use (`git var GIT_EDITOR`: `GIT_EDITOR`, `core.editor`, `VISUAL`, `EDITOR`), else `VISUAL`, `EDITOR`, `vi`. That copy is not encrypted, so it is made in a private temporary directory outside the repository (`$XDG_RUNTIME_DIR`, else `$TMPDIR` or `/tmp`), and deleted when you are done, however that ends; what the editor itself keeps elsewhere (its history, say) is not gpgnick's to remove. Without a terminal, or with `--no-interactive`, the merge fails, Git reports a conflict, and the file is left as it was, still valid; decide later with `git mergetool --tool=gpgnick PATH`, or change the file with gpgnick on one machine and merge again. (Git keeps a `.orig` copy of the file after `git mergetool` unless `mergetool.keepBackup` is `false`.)
- The result is signed with the file's key and, as the file was, encrypted to it, into `%A` (or the file after `-o`). gpgnick's own file, `$GPGNICK_FILE`, is not read or written.

`gpgnick show FILE` prints what a file holds: the `# key:` line and one line a key. A file that cannot be trusted has a line first that says why, and one that cannot be read, only that line.

## Environment Variables

| Variable | Description |
|----------|-------------|
| `GPGNICK_FILE` | The encrypted nicknames file; the plain-text one is beside it |
| `GPGNICK_GPG` | The real gpg, instead of looking on `PATH` |
| `GPGNICK_BASH` | The bash to use (4.2 or later) |
| `NO_COLOR` | Turns the editor's colors off |

## Testing

```bash
bash tests/run.sh
```

The tests use throwaway keyrings under `/tmp`; the editor and install tests drive a terminal through util-linux `script` and are skipped without it. A full run takes about two minutes.

## Compatibility

Tested on:

- Ubuntu 24.04.4 LTS
  - GnuPG 2.4.4
  - bash 5.2.21

## Disclaimer

This project is not affiliated with, endorsed by, or sponsored by GnuPG or its maintainers. "GnuPG" refers to the software developed by The GnuPG Project (https://gnupg.org) and is referenced here solely for descriptive purposes.

## License

Copyright 2026 Tianyu (Sky) Lu

The entire repository is licensed under the Apache License, Version 2.0 
(the "License"); you may not use any file in this repository except in 
compliance with the License. You may obtain a copy of the License at

```plaintext
http://www.apache.org/licenses/LICENSE-2.0
```

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.

## Author

Tianyu (Sky) Lu
