# gpgnick

<p align="right">
    <a href="../README.md">English</a> | <strong>中文</strong>
</p>

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](https://opensource.org/licenses/Apache-2.0)

一个轻量的 shell 工具，为 GnuPG 的密钥和子密钥起昵称、写备注，并提供一个 `gpg` wrapper：凡是 gpg 接受密钥的地方，都可以写 `%NICK`。

```bash
gpg -r %backup -e notes.txt
gpg -u %work --clearsign msg.txt
gpg --edit-key %backup
```

## 目录

- [概述](#概述)
- [功能特性](#功能特性)
- [前置要求](#前置要求)
- [安装](#安装)
- [用法](#用法)
- [昵称文件](#昵称文件)
- [环境变量](#环境变量)
- [测试](#测试)
- [兼容性](#兼容性)
- [免责声明](#免责声明)
- [许可证](#许可证)
- [作者](#作者)

## 概述

gpgnick 是一个脚本，承担两种角色：

- 以 `gpgnick`（或 `gpg --nick`、`gpg --nickname`）运行时，它是一个用于管理昵称和备注的终端编辑器，并提供一组处理昵称和备注的命令。
- 以 `gpg` 或 `gpg2` 运行时，它是 wrapper：`gpgnick install` 在 `PATH` 中真正的 gpg 之前放一个同名的符号链接 `gpg` 或 `gpg2`。wrapper 会把每个 `%NICK` 参数替换成该昵称所指密钥的 ID，再把全部内容交给真正的 gpg。

编辑器在 93 列下的样子（这是每把密钥都能排在一行的最窄宽度）。备注太长、所在列放不下时以 `…` 结尾，列表下方的详情框最多用三行显示它：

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

昵称都存放在一个文件中，该文件由你选择的密钥签名，从而保证它只可能出自该密钥的所有者之手。文件如果没有用对应密钥签名，就不会被用来替换 `%NICK`。

## 功能特性

- **昵称和备注**：可以给主密钥，也可以给单个子密钥（子密钥的 ID 带上 gpg 的 `!` 后缀）。
- **终端编辑界面**：先列出私钥，再列出本机只有公钥的密钥，直接在列表里编辑备注和昵称。
- **透明的 wrapper**：替换 `%NICK`、`--option=%NICK`、`-r%NICK`、`-u%NICK` 和 `-R%NICK`，直到遇到参数 `--` 为止；没有要替换的参数时，命令在 POSIX `sh` 阶段就直接交给真正的 gpg，所以调用 gpg 的程序（git、pass 等）只多付出启动 `sh` 的开销。
- **签名的文件**：昵称文件用它的密钥签名，默认还加密给这把密钥；也可以选择明文、签名的文件。
- **gpgnick 专用密钥**：初次使用时可以生成一把只用来签名和加密昵称文件的密钥。这把密钥在 gpgnick 自己的列表和编辑界面里是隐藏的（见[昵称文件](#昵称文件)）。
- **多台机器共用**：本机钥匙环里没有的密钥，它们的行原样保留。

## 前置要求

- GnuPG（`gpg`）
- bash ≥4.2（macOS 的 `/bin/bash` 是 3.2，需要用 `GPGNICK_BASH` 指向更新的版本）
- POSIX `sh`
- 仅测试需要：util-linux 的 `script`

## 安装

### 从仓库安装（推荐）

1. 克隆仓库：

   ```bash
   git clone https://github.com/lutianyu2001/gpgnick.git
   cd gpgnick
   ```

2. 安装。它会把 gpgnick 复制到 `~/.local/bin`，把 `~/.local/share/gpgnick/bin/gpg` 做成指向这份副本的链接，并在 `~/.bashrc`（macOS：`~/.bash_profile`）、`~/.zshrc` 和 `~/.config/fish/conf.d/gpgnick.fish` 里写一段配置，把链接所在的目录放到 `PATH` 最前面：

   ```bash
   bin/gpgnick install --dry-run   # see what it would do
   bin/gpgnick install
   ```

   在终端里运行、且还没有为昵称文件选过密钥时，它会让你选一把：已有的、能签名也能加密的密钥，或者一把 gpgnick 专用的新密钥（推荐）。新密钥的密码由 gpg 在终端里询问。

3. 打开一个新的 shell，确认 `PATH` 上的 `gpg` 是 wrapper：

   ```bash
   gpgnick status
   ```

再次运行 `gpgnick install` 即可更新副本。`gpgnick uninstall` 删除副本、链接和 shell 配置；昵称文件保留，gpgnick 生成的密钥会移出钥匙环，存到 `~/gpgnick-key-<KEYID>.asc`，昵称改为用它签名的明文保存。

## 用法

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

| 命令 | 说明 |
|------|------|
| `edit`（默认） | 列出密钥和子密钥并编辑（也可用 `gpg --nick`、`gpg --nickname`） |
| `list` | 打印同样的列表，以及文件里本机钥匙环没有的密钥的行 |
| `set` | 设置密钥的昵称或备注，给空值即清除。`KEY`：指纹、长 key ID 或 `%NICK` |
| `resolve` | 打印 `%NICK` 代表的 ID：指纹，子密钥带 `!` |
| `key` | 选择给文件签名的密钥，以及是加密给它（`nicks.gpg`）还是明文保存（`--plain`：`nicks.txt`） |
| `merge` | 把两个都从同一个共同版本改出来的昵称文件版本合并起来，给 Git 用（见[用 Git 同步](#用-git-同步)） |
| `show` | 打印昵称文件的文本，给 `git diff` 用 |
| `install` | 安装副本、`gpg` 链接和 shell 配置（见[安装](#安装)） |
| `uninstall` | 删除它们；昵称文件保留 |
| `status` | 真正的 gpg 是哪个、`PATH` 上的 `gpg` 是不是 wrapper、文件及其密钥 |

编辑界面的按键：

| 按键 | 作用 |
|------|------|
| `Up` / `Down`（或 `k` / `j`）、`PgUp` / `PgDn`、`Home` / `End` | 移动 |
| `Left` | 编辑昵称 |
| `Right` | 编辑备注 |
| `Enter` | 保存并退出（在输入框里：确认输入） |
| `Esc` | 不保存退出（在输入框里：恢复原样；`Ctrl-C` 也一样） |

wrapper 在 `PATH` 上时：

```bash
gpg -r %backup -e notes.txt
gpg --local-user=%work --clearsign msg.txt
gpg --edit-key %backup
```

Note: `--` 之后的参数一律不替换；要用名字以 `%` 开头的文件，在 `--` 之前写成 `./%name`。没有密钥对应的昵称，原样传给 gpg。

## 昵称文件

文件是 `~/.local/share/gpgnick/nicks.gpg`（或 `$GPGNICK_FILE`），加密给它的密钥；也可以选择明文，存为同目录下的 `nicks.txt`。两种方式都用它的密钥签名。文件内容有一行 `# key: <FINGERPRINT>`，之后每把密钥一行：

```
ID,NICK,NOTE
```

| 字段 | 含义 |
|------|------|
| `ID` | 密钥的指纹，子密钥末尾带 `!` |
| `NICK` | 字母、数字、`.`、`_`、`-`，以字母或数字开头，最多 64 个字符，不能是 `self`；可以为空 |
| `NOTE` | 任意文本，可以含逗号；可以为空 |

**gpgnick 为自己生成的密钥是隐藏的。** gpgnick 生成的、只用来签名和加密昵称文件的密钥（user ID 以 `gpgnick nicknames (` 开头）是 gpgnick 自己用的，不是用来起昵称的，所以 `gpgnick list` 和编辑界面都不显示它。要查看它，用 gpg 原生的命令：

```bash
gpg --list-secret-keys
```

`gpgnick status` 会打印文件所用密钥的指纹。请妥善保管这把密钥：没有它，加密的文件就再也读不出来（可以用 `gpg --export-secret-keys` 备份）。

### 用 Git 同步

加密的文件是一整块数据，两台机器各改一处，Git 就无法合并。让 Git 把文件交给 gpgnick 处理：`gpgnick merge` 按条目合并两个版本，`gpgnick show` 打印文件的文本，让 `git diff` 能按行显示改动。在 `.gitattributes` 里写文件在仓库中的路径：

```
path/to/nicks.gpg merge=gpgnick diff=gpgnick
```

在 Git 配置里（`~/.gitconfig`，或仓库自己的配置）写下面这些，`gpgnick` 要在 Git 运行时的 `PATH` 上，或者写完整路径：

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

`gpgnick merge` 的规则：

- 两个版本，以及不为空的共同祖先，都必须由各自文件里写的那把密钥签名，而且这把密钥的私钥部分在本机钥匙环里；否则什么都不合并。
- 每把密钥或子密钥单独合并，昵称和备注作为一个整体：两边相同，或只有一边改过，就采用改动（删除也算改动）。同一把密钥在两边改成了不同的内容、合并后同一个昵称会属于两把密钥、或者两边文件所用的密钥不同，都算冲突。
- 在终端里，每个冲突逐个询问：采用某一边的值、输入新值，或放弃。两边只叫 A 和 B，因为 `git pull --rebase` 时 Git 会把两边对调。也可以选择把所有冲突一起放到编辑器里决定：合并后的文件作为文本，每个冲突夹在 Git 风格的标记（`<<<<<<< A`、`||||||| common ancestor`、`=======`、`>>>>>>> B`）之间，留下想要的行、删掉标记即可；gpgnick 会检查你保存的内容，不能用就再问。编辑器和 Git 用的一样（`git var GIT_EDITOR`：`GIT_EDITOR`、`core.editor`、`VISUAL`、`EDITOR`），否则依次是 `VISUAL`、`EDITOR`、`vi`。这份副本没有加密，所以放在仓库之外的私有临时目录里（先 `$XDG_RUNTIME_DIR`，否则 `$TMPDIR` 或 `/tmp`），无论怎样结束都会在你用完后删除；编辑器自己在别处留下的东西（比如历史记录）不归 gpgnick 管。没有终端，或加了 `--no-interactive`，合并就失败，Git 报告冲突，文件保持原样，仍然有效；之后用 `git mergetool --tool=gpgnick PATH` 逐个决定，或者在一台机器上用 gpgnick 改好文件再合并。（`git mergetool` 之后 Git 会留下一份 `.orig` 备份，除非 `mergetool.keepBackup` 设为 `false`。）
- 结果用文件的密钥签名，原文件加密的，结果也加密给它，写进 `%A`（或 `-o` 后面的文件）。gpgnick 自己的文件 `$GPGNICK_FILE` 不会被读取或写入。

`gpgnick show FILE` 打印文件的内容：`# key:` 一行，之后每把密钥一行。不可信的文件，最前面多一行说明原因；读不出来的文件，只有那一行。

## 环境变量

| 变量 | 说明 |
|------|------|
| `GPGNICK_FILE` | 加密的昵称文件；明文文件在它旁边 |
| `GPGNICK_GPG` | 真正的 gpg；设置后不从 `PATH` 上查找 |
| `GPGNICK_BASH` | 使用的 bash（4.2 或更新） |
| `NO_COLOR` | 关闭编辑界面的颜色 |

## 测试

```bash
bash tests/run.sh
```

测试使用 `/tmp` 下的临时钥匙环；编辑界面和安装的测试通过 util-linux 的 `script` 模拟终端，没有它时跳过。完整运行约需两分钟。

## 兼容性

Tested on:

- Ubuntu 24.04.4 LTS
  - GnuPG 2.4.4
  - bash 5.2.21

## 免责声明

This project is not affiliated with, endorsed by, or sponsored by GnuPG or its maintainers. "GnuPG" refers to the software developed by The GnuPG Project (https://gnupg.org) and is referenced here solely for descriptive purposes.

## 许可证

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

## 作者

Tianyu (Sky) Lu
