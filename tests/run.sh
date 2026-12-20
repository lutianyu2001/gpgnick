#!/bin/sh
# shellcheck disable=SC2016,SC2015,SC2059  # inner shells' quotes; ok and bad never fail; k sends escapes
# Tests gpgnick in isolation: throwaway GnuPG homes, keys and nick file in a temporary directory, removed at the end;
# the user's own keys and file are never touched.
#
#   tests/run.sh        (the editor's tests need util-linux script(1) and are skipped without it)
#
# Prints one line per check and exits 1 when any failed. POSIX sh; needs gpg and bash 4.2 or later.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd -P)
N=$repo/bin/gpgnick
# Under /tmp, not $TMPDIR: gpg-agent puts its socket in GNUPGHOME, and macOS limits a socket path to 104 bytes.
T=$(mktemp -d /tmp/gpgnick-test.XXXXXX)
T=$(cd "$T" && pwd -P)
export GNUPGHOME="$T/g" GPGNICK_FILE="$T/nicks.gpg"
unset GPGNICK_GPG
# the real gpg first on PATH: a directory whose gpg is an installed gpgnick is left out
p=; set -f; IFS=:
for d in $PATH; do grep -qs gpgnick "$d/gpg" || p=${p:+$p:}$d; done
unset IFS; set +f; PATH=$p; export PATH
# never a passphrase window on the desktop: what asks for one here asks on the terminal, or fails
unset DISPLAY WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS
cleanup() {
    GNUPGHOME=$T/g gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g2 gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g3 gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g4 gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g5 gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g6 gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g7 gpgconf --kill gpg-agent 2>/dev/null
    rm -rf "$T"
}
trap cleanup EXIT
# interrupted: stop here (cleaning up on the way out), not go on without $T and fail what is left
trap 'exit 130' INT TERM

failures=0
ok() { echo "ok    $1"; }
bad() { echo "FAIL  $1"; [ $# -lt 2 ] || printf '      %s\n' "$2"; failures=$((failures + 1)); }
expect() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got [$3], want [$2]"; fi; }
contains() { case $3 in *"$2"*) ok "$1" ;; *) bad "$1" "[$3] lacks [$2]" ;; esac; }
lacks() { case $3 in *"$2"*) bad "$1" "[$3] has [$2]" ;; *) ok "$1" ;; esac; }
gen() { gpg --batch --pinentry-mode loopback --passphrase '' "$@" >/dev/null 2>&1; }
fpr_of() { gpg --with-colons --list-keys "$1" | awk -F: '$1=="fpr"{print $10; exit}'; }
# subfpr CAP: the fingerprint of Alice's subkey that has capability CAP (e or s)
subfpr() {
    gpg --with-colons --list-keys Alice | awk -F: -v c="$1" '$1=="sub"&&$12~c{f=1;next} f&&$1=="fpr"{print $10;exit}'
}

# --- keys: Alice (secret: certify-only primary, an encryption and a signing subkey), Bob (public only)
mkdir -p "$T/g" "$T/g2" && chmod 700 "$T/g" "$T/g2"
gen --quick-gen-key 'Alice <alice@invalid>' ed25519 cert 1d
A=$(fpr_of Alice)
[ -n "$A" ] || { echo "cannot make a test key"; exit 1; }
gen --quick-add-key "$A" cv25519 encr 1d
gen --quick-add-key "$A" ed25519 sign 1d
AE=$(subfpr e) AS=$(subfpr s)
GNUPGHOME=$T/g2 gen --quick-gen-key 'Bob <bob@invalid>' ed25519 default 1d
GNUPGHOME=$T/g2 gpg --export Bob | gpg --import >/dev/null 2>&1
B=$(fpr_of Bob)
echo hello >"$T/msg"

# --- listing
out=$("$N" list 2>&1)
contains "list: the secret group comes first" "Secret keys (1)" "$out"
contains "list: then the public-only group" "Public keys only (1)" "$out"
expect "list: Alice is listed once" 1 "$(printf '%s\n' "$out" | grep -c "$A")"
contains "list: subkeys are listed" "${AE#????????????????????????}" "$out"
contains "list: capabilities as gpg shows them" "[C]" "$out"
first=$(printf '%s\n' "$out" | grep -n 'Secret keys' | cut -d: -f1)
second=$(printf '%s\n' "$out" | grep -n 'Public keys only' | cut -d: -f1)
[ "$first" -lt "$second" ] && ok "list: order" || bad "list: order" "$out"
HEAD='  Type  Algorithm Key ID            Created     Expires     Usage  Nickname       Note'
expect "list: the column labels are the first line" "$HEAD" "$(printf '%s\n' "$out" | head -n 1)"
expect "list: and only once, not under each group" 1 "$(printf '%s\n' "$out" | grep -c 'Algorithm')"
expect "list: the first group follows them" "Secret keys (1)" "$(printf '%s\n' "$out" | sed -n 2p)"
mkdir -p "$T/g6" && chmod 700 "$T/g6"
expect "list: with no keys, no column labels" "no keys" "$(GNUPGHOME=$T/g6 GPGNICK_FILE=$T/none.gpg "$N" list 2>&1)"

# --- key and set
out=$("$N" set "$A" --nick alice 2>&1)
contains "set: refused before a key is chosen" "no key chosen for the nicknames file" "$out"
"$N" key "$B" >/dev/null 2>&1 && bad "key: a public-only key is refused" || ok "key: a public-only key is refused"
"$N" key Alice >/dev/null 2>&1
expect "key: set" "$A" "$("$N" key)"
[ -f "$GPGNICK_FILE" ] && ok "the file is made" || bad "the file is made"
gpg --list-packets --list-only "$GPGNICK_FILE" >/dev/null 2>&1 && ok "the file is gpg data" || bad "the file is gpg data"
lacks "the file is not plain text" "# key:" "$(cat "$GPGNICK_FILE")"
"$N" set "$A" --nick alice --note 'main key, 主密钥' 2>/dev/null
"$N" set "$AE" --nick enc 2>/dev/null
"$N" set "$(echo "$AS" | cut -c25-)" --nick sig --note 'by key ID' 2>/dev/null
"$N" set "$B" --nick bob 2>/dev/null
expect "resolve: a primary key" "$A" "$("$N" resolve alice)"
expect "resolve: a subkey gets !" "$AE!" "$("$N" resolve %enc)"
expect "resolve: set by key ID" "$AS!" "$("$N" resolve sig)"
contains "note: commas and CJK kept" "main key, 主密钥" "$("$N" list)"
# each label starts in the column of what it is over, in the line of Alice's key
expect "list: the labels are over their columns" aligned "$("$N" list | awk -v id="${A#????????????????????????}" '
    function at(s, t, from) { return index(substr(s, from), t) + from - 1 }
    NR == 1 { h = $0 }
    index($0, id) && !l { l = $0 }
    END {
        split(l, f, " ")
        n = split("Type|Algorithm|Key ID|Created|Expires|Usage|Nickname|Note", lab, "|")
        hp = 1; lp = 1; drift = 0
        for (i = 1; i <= n; i++) {
            hp = at(h, lab[i], hp); lp = at(l, f[i], lp)
            if (hp != lp) drift = 1
            hp += length(lab[i]); lp += length(f[i])
        }
        print drift ? "drift" : "aligned"
    }')"
for bad_nick in self 'a b' 'x,y' -lead "$(printf 'x%.0s' $(seq 65))"; do
    "$N" set %alice --nick "$bad_nick" >/dev/null 2>&1 && bad "set: refuses nickname [$bad_nick]" ||
        ok "set: refuses nickname [$bad_nick]"
done
out=$("$N" set %enc --nick alice 2>&1)
contains "set: a nickname is taken once" "already the nickname" "$out"
"$N" set %bob --nick '' 2>/dev/null
"$N" resolve bob >/dev/null 2>&1 && bad "set: an empty nickname clears it" || ok "set: an empty nickname clears it"
expect "decrypted: the key line and a line a key" \
    "# key: $A|$A,alice,main key, 主密钥|$AE!,enc,|$AS!,sig,by key ID" \
    "$(gpg -q -d "$GPGNICK_FILE" 2>/dev/null | grep -v '^# gpgnick' | paste -sd'|' -)"

# --- lines for keys not in this keyring are kept
OTHER=0123456789ABCDEF0123456789ABCDEF01234567
"$N" set "$OTHER" --nick elsewhere --note 'another machine' 2>/dev/null
"$N" set %alice --note 'main key' 2>/dev/null
contains "a key from elsewhere is kept" "$OTHER,elsewhere,another machine" "$(gpg -q -d "$GPGNICK_FILE" 2>/dev/null)"
contains "list: shows it apart" "not in this keyring" "$("$N" list)"
# a subkey written without ! is put right
{ gpg -q -d "$GPGNICK_FILE" 2>/dev/null | sed "s/^$AS!,/$AS,/"; } | gpg -q --batch --yes -r "$A" -e -o "$GPGNICK_FILE"
"$N" set %sig --note 'fixed' 2>/dev/null
contains "a subkey's ID gets its ! back" "$AS!,sig,fixed" "$(gpg -q -d "$GPGNICK_FILE" 2>/dev/null)"
out=$("$N" set "$(echo "$AS" | cut -c33-)" --nick short 2>&1)
contains "set: a short key ID is refused" "short key ID" "$out"

# --- the file is signed by its key, and used only then
contains "the file is signed by its key" "VALIDSIG $AS" "$(gpg --status-fd 1 -d "$GPGNICK_FILE" 2>/dev/null)"
contains "status: the signature is good" "signature:   good" "$("$N" status)"
cp "$GPGNICK_FILE" "$T/good.gpg"
# signed, but its ID written without ! (set before the subkey was here): resolve finds the subkey
{ gpg -q -d "$GPGNICK_FILE" 2>/dev/null | sed "s/^$AS!,/$AS,/"; } |
    gpg -q --batch --yes -u "$A" -r "$A" -s -e -o "$GPGNICK_FILE"
expect "resolve: a subkey's ID without ! gets it" "$AS!" "$("$N" resolve sig 2>&1)"
cp "$GPGNICK_FILE" "$T/nobang.gpg"
# not signed: anyone with the public key can make one
gpg -q -d "$T/good.gpg" 2>/dev/null | gpg -q --batch --yes -r "$A" -e -o "$T/unsigned.gpg"
cp "$T/unsigned.gpg" "$GPGNICK_FILE"
out=$("$N" resolve alice 2>&1)
contains "unsigned: resolve refuses it" "it is not signed" "$out"
lacks "unsigned: resolve prints no ID" "$A" "$out"
contains "unsigned: list warns" "cannot be trusted" "$("$N" list 2>&1)"
expect "every warning starts with [gpgnick]" "" "$("$N" list 2>&1 >/dev/null | grep -v '^\[gpgnick\] ')"
printf '# recipient: %s\n\033[31mbad,x,\n' "$A" | gpg -q --batch --yes -r "$A" -e -o "$T/escape.gpg"
out=$(GPGNICK_FILE=$T/escape.gpg "$N" list 2>&1 >/dev/null)
contains "a line from the file is reported" "is not a fingerprint" "$out"
lacks "with its control characters replaced" "$(printf '\033')" "$out"
contains "unsigned: status says so" "signature:   it is not signed" "$("$N" status)"
"$N" set %alice --note 'main key' 2>/dev/null
expect "unsigned: a save signs it" "$A" "$("$N" resolve alice 2>&1)"
# signed by another key: one that claims to be the file's key, and one that names itself
gpg --export "$A" | GNUPGHOME=$T/g2 gpg --import >/dev/null 2>&1
gpg -q -d "$T/good.gpg" 2>/dev/null |
    GNUPGHOME=$T/g2 gpg -q --batch --yes --trust-model always -u "$B" -r "$A" -s -e -o "$GPGNICK_FILE" 2>/dev/null
contains "signed by another: refused" "signed by $B, not by the key it names" "$("$N" resolve alice 2>&1)"
gpg -q -d "$T/good.gpg" 2>/dev/null | sed "s/^# key: .*/# key: $B/" |
    GNUPGHOME=$T/g2 gpg -q --batch --yes --trust-model always -u "$B" -r "$A" -s -e -o "$GPGNICK_FILE" 2>/dev/null
contains "signed by another named as the key: refused" "secret part is not here" "$("$N" resolve alice 2>&1)"
out=$("$N" set %alice --note x 2>&1)
contains "set: gpg's reason when it cannot sign" "could not sign with and encrypt to $B: " "$out"
cp "$T/good.gpg" "$GPGNICK_FILE"
gpg -q -d "$T/good.gpg" 2>/dev/null | sed "s/^# key: /# recipient: /" |
    gpg -q --batch --yes -u "$A" -r "$A" -s -e -o "$GPGNICK_FILE"
expect "an old file, with a recipient: line, is still read" "$A" "$("$N" resolve alice 2>&1)"
cp "$T/good.gpg" "$GPGNICK_FILE"

# --- in plain text, still signed: nicks.txt instead of nicks.gpg
PF=${GPGNICK_FILE%.gpg}.txt
out=$("$N" key "$A" --plain 2>&1)
contains "plain: says what it means" "anyone who can read that file can read them" "$out"
contains "plain: says where it is" "$PF is signed with $A, in plain text" "$out"
[ -f "$PF" ] && [ ! -e "$GPGNICK_FILE" ] && ok "plain: nicks.txt takes the place of nicks.gpg" ||
    bad "plain: nicks.txt takes the place of nicks.gpg"
contains "plain: is signed" "BEGIN PGP SIGNED MESSAGE" "$(cat "$PF")"
contains "plain: and can be read as it is" ",alice,main key" "$(cat "$PF")"
expect "plain: is used" "$A" "$("$N" resolve alice 2>&1)"
contains "plain: status says so" "(plain text)" "$("$N" status)"
cp "$PF" "$T/plain.txt"
sed 's/,alice,/,alicf,/' "$T/plain.txt" >"$PF"
contains "plain: a line changed is refused" "its signature is bad" "$("$N" resolve alicf 2>&1)"
printf '# recipient: %s\n%s,alice,\n' "$A" "$B" >"$PF"
contains "plain: one not signed is refused, as one put in place of nicks.gpg would be" "it is not signed" \
    "$("$N" resolve alice 2>&1)"
cp "$T/plain.txt" "$PF"; cp "$T/good.gpg" "$GPGNICK_FILE"
contains "plain: with both there, nicks.gpg is used, and that said" "both there; the first is used" \
    "$("$N" resolve alice 2>&1 >/dev/null)"
rm -f "$GPGNICK_FILE"
"$N" key --encrypt >/dev/null 2>&1
[ -f "$GPGNICK_FILE" ] && [ ! -e "$PF" ] && ok "plain: --encrypt brings nicks.gpg back" ||
    bad "plain: --encrypt brings nicks.gpg back"
expect "plain: with the same key" "$A" "$("$N" key)"
contains "plain: --plain needs a key chosen first" "no key chosen yet" \
    "$(GPGNICK_FILE=$T/none.gpg "$N" key --plain 2>&1)"

# --- the key gone: Carol's, which this keyring does not have
GNUPGHOME=$T/g2 gen --quick-gen-key 'Carol <carol@invalid>' default default 1d
C=$(GNUPGHOME=$T/g2 fpr_of Carol)
GNUPGHOME=$T/g2 gpg --batch --pinentry-mode loopback --passphrase '' -a --export-secret-keys "$C" >"$T/carol.asc" 2>/dev/null
printf '# key: %s\n%s,carols,\n' "$C" "$A" | GNUPGHOME=$T/g2 gpg -q --batch --clearsign -u "$C" -o "$T/c.txt"
contains "key gone, plain: its signature cannot be checked" "is not here, so its signature cannot be checked" \
    "$(GPGNICK_FILE=$T/c.gpg "$N" resolve carols 2>&1)"
printf '# key: %s\n%s,carols,\n' "$C" "$A" | GNUPGHOME=$T/g2 gpg -q --batch -u "$C" -r "$C" -s -e -o "$T/lost.gpg"
out=$(GPGNICK_FILE=$T/lost.gpg "$N" list 2>&1)
contains "key gone, encrypted: says so" "no key in this keyring can decrypt it" "$out"
contains "key gone, encrypted: and what can be done" "delete $T/lost.gpg yourself" "$out"
# signed again from the command line: the owner vouches for what is in it
cp "$T/c.txt" "$T/c2.txt"
contains "key gone, plain: can be signed again with a key that is here" "you vouch for what is in it" \
    "$(GPGNICK_FILE=$T/c2.gpg "$N" key "$A" --plain 2>&1)"
expect "key gone, plain: and is used then" "$A" "$(GPGNICK_FILE=$T/c2.gpg "$N" resolve carols 2>&1)"
# a key that can only sign: enough for a file in plain text, not for an encrypted one
mkdir -p "$T/g5" && chmod 700 "$T/g5"
GNUPGHOME=$T/g5 gen --quick-gen-key 'Sid <sid@invalid>' ed25519 sign 1d
contains "key: one that can only sign cannot encrypt" "no usable encryption subkey" \
    "$(GNUPGHOME=$T/g5 GPGNICK_FILE=$T/s.gpg "$N" key Sid 2>&1)"
GNUPGHOME=$T/g5 GPGNICK_FILE=$T/s.gpg "$N" key Sid --plain >/dev/null 2>&1
[ -f "$T/s.txt" ] && ok "key: but can sign a file in plain text" || bad "key: but can sign a file in plain text"

# --- one writer at a time, and only over the file that was read
mkdir "$GPGNICK_FILE.lock"
out=$("$N" set %alice --note locked 2>&1)
contains "lock: a held lock stops a save" "nicks.gpg.lock is there" "$out"
rmdir "$GPGNICK_FILE.lock"
lacks "lock: and nothing was written" "locked" "$("$N" list)"
"$N" set %alice --note 'main key' 2>/dev/null
[ ! -e "$GPGNICK_FILE.lock" ] && ok "lock: let go after a save" || bad "lock: let go after a save"

# --- the editor's columns: a character is two columns when it is wide, else one
if [ "$(LC_ALL=C.UTF-8 bash -c 'x=é; echo ${#x}' 2>/dev/null)" = 1 ]; then
    w=$(LC_ALL=C.UTF-8 bash -c 'eval "$(sed -n "/^tui_clip() {/,/^tui_width()/p" "$1")"
        for t in "a—b" "€5…" "主密钥" "한국" "😀x"; do tui_width "$t"; printf "%s " "$TUI_W"; done
        tui_clip "主密钥abc" 5; printf "%s %s" "$TUI_CLIPPED" "$TUI_W"' _ "$N")
    expect "columns: narrow and wide characters, and a cut" "3 3 6 4 3 主密 4" "$w"
else
    echo "skip  columns (no C.UTF-8 locale)"
fi

# --- the wrapper
mkdir -p "$T/home"
printf 'export FOO=1\n' >"$T/home/.bashrc"
H="env -u XDG_DATA_HOME -u XDG_BIN_HOME -u XDG_CONFIG_HOME HOME=$T/home"
LB=$T/home/.local/bin LD=$T/home/.local/share/gpgnick/bin
$H "$N" install bash >/dev/null
expect "install: keeps .bashrc as it was beside it" "export FOO=1" "$(cat "$T/home/.bashrc.gpgnick~")"
[ -f "$LB/gpgnick" ] && [ ! -L "$LB/gpgnick" ] && ok "install: copies itself to ~/.local/bin" ||
    bad "install: copies itself to ~/.local/bin"
cmp -s "$N" "$LB/gpgnick" && ok "install: the copy is this program" || bad "install: the copy is this program"
[ -x "$LB/gpgnick" ] && ok "install: the copy can be run" || bad "install: the copy can be run"
expect "install: gpg leads to the copy" "$LB/gpgnick" "$(readlink "$LD/gpg")"
contains "install: writes the block into .bashrc" "# >>> gpgnick install >>>" "$(cat "$T/home/.bashrc")"
contains "install: keeps what .bashrc had" "export FOO=1" "$(cat "$T/home/.bashrc")"
expect "install: the block puts gpg first" "$LD/gpg" \
    "$(env -i HOME="$T/home" PATH=/usr/bin:/bin bash -c '. "$HOME/.bashrc"; type -P gpg')"
expect "install: the block does not add it twice" 1 \
    "$(env -i HOME="$T/home" PATH=/usr/bin:/bin bash -c '. "$HOME/.bashrc"; . "$HOME/.bashrc"; echo "$PATH"' |
        tr : '\n' | grep -cx "$LD")"
before=$(cat "$T/home/.bashrc")
expect "install: every line it prints starts with [gpgnick]" "" \
    "$($H "$N" install bash 2>&1 | grep -v '^\[gpgnick\] ')"
contains "install: with no terminal, does not ask for the file's key" "no key chosen for the nicknames file yet" \
    "$(GPGNICK_FILE=$T/k0.gpg $H "$N" install --no-rc 2>&1 </dev/null)"
out=$($H "$N" install bash 2>&1 </dev/null)
contains "install: with a key chosen, says which" "is signed with" "$out"
contains "install: and ends with what is left to do" "open a new shell" "$(printf '%s\n' "$out" | tail -n 1)"
$H "$LB/gpgnick" install bash >/dev/null && ok "install: again, from the copy" || bad "install: again, from the copy"
expect "install: twice writes one block" "$before" "$(cat "$T/home/.bashrc")"
contains "install: from the copy, says how to update" "run install from the new gpgnick" \
    "$(cd "$T" && $H "$LB/gpgnick" install --no-rc)"
# a gpgnick in this directory that is not the one running: every command says so, on stderr, and how to run the one here
mkdir -p "$T/newer"
cp "$N" "$T/newer/gpgnick"
lacks "note: not for the same one" "not the one in this directory" "$(cd "$T/newer" && $H "$LB/gpgnick" version 2>&1)"
sed 's/^VERSION=.*/VERSION=9.9.9/' "$N" >"$T/newer/gpgnick"
out=$(cd "$T/newer" && $H "$LB/gpgnick" resolve alice 2>&1 >/dev/null)
contains "note: the installed one is running" "running the installed gpgnick $(sed -n 's/^VERSION=//p' "$N")" "$out"
contains "note: not the one here" "not the one in this directory: ./gpgnick (9.9.9, newer)" "$out"
lacks "note: no line on how to switch" "to switch" "$out"
expect "note: stdout is the command's alone" "$A" "$(cd "$T/newer" && $H "$LB/gpgnick" resolve alice 2>/dev/null)"
contains "note: install too" "not the one in this directory: ./gpgnick" \
    "$(cd "$T/newer" && $H "$LB/gpgnick" install --no-rc 2>&1)"
contains "note: gpg --nick too" "not the one in this directory: ./gpgnick" \
    "$(cd "$T/newer" && $H PATH="$LD:$PATH" gpg --nick list 2>&1 >/dev/null)"
lacks "note: not from the wrapper" "not the one in this directory" \
    "$(cd "$T/newer" && $H PATH="$LD:$PATH" gpg -k %alice 2>&1 >/dev/null)"
sed 's/^VERSION=.*/VERSION=0.0.1/' "$N" >"$T/newer/gpgnick"
contains "note: an older one here" "(0.0.1, older)" "$(cd "$T/newer" && $H "$LB/gpgnick" version 2>&1)"
cp "$N" "$T/newer/gpgnick"; echo '# changed' >>"$T/newer/gpgnick"
contains "note: a changed one of the same version" "the same version, changed" \
    "$(cd "$T/newer" && $H "$LB/gpgnick" version 2>&1)"
# only ./gpgnick: elsewhere, typing gpgnick cannot be taken for running the one in a subdirectory
mkdir -p "$T/repo/bin"; sed 's/^VERSION=.*/VERSION=9.9.9/' "$N" >"$T/repo/bin/gpgnick"
lacks "note: not for ./bin/gpgnick" "not the one in this directory" "$(cd "$T/repo" && $H "$LB/gpgnick" version 2>&1)"
sed 's/^VERSION=.*/VERSION=0.0.1/' "$N" >"$LB/gpgnick"
contains "install: over an older copy, says so" "gpgnick 0.0.1 to" "$($H "$N" install --no-rc)"
cmp -s "$N" "$LB/gpgnick" && ok "install: and updates it" || bad "install: and updates it"
# a link left by hand in ~/.local/bin is replaced by a copy, and the program it led to is untouched
cp "$N" "$T/other-gpgnick"; rm -f "$LB/gpgnick"; ln -s "$T/other-gpgnick" "$LB/gpgnick"
$H "$N" install bash >/dev/null
[ ! -L "$LB/gpgnick" ] && cmp -s "$N" "$T/other-gpgnick" && ok "install: replaces a link, not what it leads to" ||
    bad "install: replaces a link, not what it leads to"
$H "$N" install fish >/dev/null
contains "install: fish gets a conf.d file" "set -gx PATH" "$(cat "$T/home/.config/fish/conf.d/gpgnick.fish")"
$H "$N" install zsh --dry-run >/dev/null
[ ! -e "$T/home/.zshrc" ] && ok "install: --dry-run writes nothing" || bad "install: --dry-run writes nothing"
W="env PATH=$LD:$PATH"
contains "status: sees the wrapper" "the wrapper" "$($W "$N" status)"
expect "status: the real gpg is not another copy's link" "real gpg:    $(command -v gpg)" \
    "$($W "$N" status | grep '^real gpg' | sed 's/ (.*//')"
$W gpg -q --batch --yes -r %enc -o "$T/m1" -e "$T/msg" 2>/dev/null
contains "wrapper: -r %NICK encrypts to that subkey" "keyid $(echo "$AE" | cut -c25-)" \
    "$(gpg --list-packets --list-only "$T/m1" 2>&1)"
$W gpg -q --batch --yes --recipient=%alice -o "$T/m2" -e "$T/msg" 2>/dev/null
expect "wrapper: --option=%NICK" hello "$(gpg -q -d "$T/m2" 2>/dev/null)"
$W gpg -q --batch --yes -u %sig -o "$T/m3" --clearsign "$T/msg" 2>/dev/null
contains "wrapper: -u %NICK signs with that subkey" "$AS" "$(gpg --verify "$T/m3" 2>&1)"
$W gpg -q --batch --yes -r%enc -o "$T/m4" -e "$T/msg" 2>/dev/null
contains "wrapper: -r%NICK, attached" "keyid $(echo "$AE" | cut -c25-)" "$(gpg --list-packets --list-only "$T/m4" 2>&1)"
(umask 022; gpg -q --batch --yes -r "$A" -o "$T/u1" -e "$T/msg"; $W gpg -q --batch --yes -r %enc -o "$T/u2" -e "$T/msg")
# shellcheck disable=SC2012  # only the mode, of a file made just now
expect "wrapper: gpg's files get the user's umask" "$(ls -l "$T/u1" | cut -c1-10)" "$(ls -l "$T/u2" | cut -c1-10)"
# a gpg that shows what it was given (and is the real one for gpgnick's own calls)
G=$(command -v gpg)
printf '#!/bin/sh\ncase " $* " in *" --decrypt "* | *" --list-keys "* | *" --list-secret-keys "*) exec %s "$@" ;; esac\necho "ARGS $*"\n' \
    "$G" >"$T/showgpg"
chmod +x "$T/showgpg"
expect "wrapper: -u%NICK and -R%NICK" "ARGS -u$AS! -R$AE! -e" "$(GPGNICK_GPG=$T/showgpg $W gpg -u%sig -R%enc -e)"
cp "$GPGNICK_FILE" "$T/kept.gpg"; cp "$T/nobang.gpg" "$GPGNICK_FILE"
expect "wrapper: a subkey's ID without ! gets it" "ARGS -u $AS! -r $A" "$(GPGNICK_GPG=$T/showgpg $W gpg -u %sig -r %alice)"
cp "$T/unsigned.gpg" "$GPGNICK_FILE"
out=$(GPGNICK_GPG=$T/showgpg $W gpg -r %alice 2>&1)
contains "wrapper: an unsigned file is not used" "ARGS -r %alice" "$out"
contains "wrapper: and says why" "it is not signed" "$out"
cp "$T/kept.gpg" "$GPGNICK_FILE"
out=$($W gpg -k -- %alice 2>&1)
contains "wrapper: nothing after -- is replaced" "No public key" "$out"
out=$($W gpg -k %nobody 2>&1)
contains "wrapper: an unknown nickname goes to gpg as it is" "No public key" "$out"
expect "wrapper: plain commands are gpg's" "$(gpg --version | head -1)" "$($W gpg --version | head -1)"
contains "wrapper: gpg --nick runs gpgnick" "Secret keys" "$($W gpg --nick list)"
contains "wrapper: gpg --nickname too" "$A" "$($W gpg --nickname resolve alice)"
printf 'touch %s/bash-env-ran\n' "$T" >"$T/benv"
BASH_ENV=$T/benv $W gpg -k %alice >/dev/null 2>&1
[ ! -e "$T/bash-env-ran" ] && ok "wrapper: BASH_ENV is not run" || bad "wrapper: BASH_ENV is not run"
expect "wrapper: exit status is gpg's" 2 "$($W gpg -k %nobody >/dev/null 2>&1; echo $?)"
out=$(GPGNICK_GPG=$LD/gpg $W gpg --version 2>&1)
contains "wrapper: GPGNICK_GPG naming the wrapper is refused" "no gpg on PATH besides" "$out"
mv "$GPGNICK_FILE" "$T/kept.gpg"
echo garbage >"$GPGNICK_FILE"
out=$($W gpg -k %alice 2>&1)
contains "wrapper: an unreadable file is reported" "cannot read" "$out"
mv -f "$T/kept.gpg" "$GPGNICK_FILE"
out=$($H "$N" uninstall)
[ ! -e "$LD/gpg" ] && ok "uninstall: removes the link" || bad "uninstall: removes the link"
[ ! -e "$LB/gpgnick" ] && ok "uninstall: removes the copy" || bad "uninstall: removes the copy"
expect "uninstall: .bashrc is as it was" "export FOO=1" "$(cat "$T/home/.bashrc")"
contains "uninstall: keeps .bashrc with the block beside it" "# >>> gpgnick install >>>" "$(cat "$T/home/.bashrc.gpgnick~")"
[ ! -e "$T/home/.config/fish/conf.d/gpgnick.fish" ] && ok "uninstall: fish's file goes" ||
    bad "uninstall: fish's file goes"
[ -f "$GPGNICK_FILE" ] && ok "uninstall: the nicknames stay" || bad "uninstall: the nicknames stay"
contains "uninstall: says so" "kept $GPGNICK_FILE" "$out"
mkdir -p "$LD" && touch "$LD/gpg"
$H "$N" install --no-rc >/dev/null 2>&1 && bad "install: leaves a gpg that is not its own" ||
    ok "install: leaves a gpg that is not its own"
$H "$N" uninstall --no-rc >/dev/null 2>&1
[ -f "$LD/gpg" ] && ok "uninstall: leaves a gpg that is not its own" || bad "uninstall: leaves a gpg that is not its own"
rm -f "$LD/gpg"; mkdir -p "$LB"; echo 'not ours' >"$LB/gpgnick"
$H "$N" install --no-rc >/dev/null 2>&1 && bad "install: leaves a gpgnick that is not its own" ||
    ok "install: leaves a gpgnick that is not its own"

# --- git: show and merge, on files of any name, never gpgnick's own
MG=$T/mg
mkdir -p "$MG"
mgn() { _f=$MG/$1.gpg; shift; GPGNICK_FILE=$_f "$N" "$@" 2>&1; }
# side NAME KEY OPTIONS: a copy of the base as NAME.gpg, with KEY set so
side() { cp "$MG/base.gpg" "$MG/$1.gpg"; _s=$1; shift; mgn "$_s" set "$@" >/dev/null; }
# mtext FILE: what a file of $MG holds, but for the first comment; sum FILE: its checksum
mtext() { gpg -q -d "$MG/$1" 2>/dev/null | grep -v '^# gpgnick'; }
sum() { cksum <"$MG/$1"; }
# mrg ARGS: gpgnick merge, never asking, with nothing to read
mrg() { "$N" merge --no-interactive "$@" </dev/null 2>&1; }
own=$(cksum <"$GPGNICK_FILE")
FAKE1=0123456789ABCDEF0123456789ABCDEF01234567 FAKE2=89ABCDEF0123456789ABCDEF0123456789ABCDEF
mgn base key Alice >/dev/null
mgn base set "$A" --nick alice --note main >/dev/null
mgn base set "$B" --nick bob >/dev/null
mgn base set "$AS" --nick sigkey >/dev/null

# keys changed on each side
side o1 "$B" --nick bobby
side t1 "$A" --note 'new note'
out=$(mrg "$MG/base.gpg" "$MG/o1.gpg" "$MG/t1.gpg" nicks.gpg); rc=$?
expect "merge: keys changed on each side, merged" 0 "$rc"
expect "merge: both changes are in, in A's order" "# key: $A
$A,alice,new note
$B,bobby,
$AS!,sigkey," "$(mtext o1.gpg)"
contains "merge: the result is signed good" "signature:   good" "$(GPGNICK_FILE=$MG/o1.gpg "$N" status 2>&1)"
lacks "merge: and still encrypted" "# key:" "$(cat "$MG/o1.gpg")"
expect "merge: every line it prints starts with [gpgnick]" "" "$(printf '%s\n' "$out" | grep -v '^\[gpgnick\] ')"
[ -z "$(find "$MG" -name '*.tmp')" ] && ok "merge: no temporary file is left" || bad "merge: no temporary file is left"
# -o: the result elsewhere
side o2 "$B" --nick bobby
side t2 "$A" --note 'new note'
before=$(sum o2.gpg)
mrg -o "$MG/out2.gpg" "$MG/base.gpg" "$MG/o2.gpg" "$MG/t2.gpg" >/dev/null; rc=$?
expect "merge: -o, merged" 0 "$rc"
expect "merge: -o leaves A as it was" "$before" "$(sum o2.gpg)"
contains "merge: and has the result there" "$A,alice,new note" "$(mtext out2.gpg)"
# the same change on both sides; deleting what the other side left alone; new keys on each side, A's first
side o3 "$B" --nick same
side t3 "$B" --nick same
mrg "$MG/base.gpg" "$MG/o3.gpg" "$MG/t3.gpg" >/dev/null
expect "merge: the same change on both sides, once" 1 "$(mtext o3.gpg | grep -c ",same,")"
side o4 "$B" --nick ''
cp "$MG/base.gpg" "$MG/t4.gpg"
mrg "$MG/base.gpg" "$MG/o4.gpg" "$MG/t4.gpg" >/dev/null; rc=$?
expect "merge: deleted here, left alone there, merged" 0 "$rc"
lacks "merge: and deleted" "$B" "$(mtext o4.gpg)"
cp "$MG/base.gpg" "$MG/o4.gpg"
side t4 "$B" --nick ''
mrg "$MG/base.gpg" "$MG/o4.gpg" "$MG/t4.gpg" >/dev/null
lacks "merge: left alone here, deleted there, deleted" "$B" "$(mtext o4.gpg)"
side o4 "$FAKE1" --nick other1
side t4 "$FAKE2" --nick other2
mrg "$MG/base.gpg" "$MG/o4.gpg" "$MG/t4.gpg" >/dev/null
expect "merge: keys this keyring lacks are entries too, A's first" "$FAKE1,other1,
$FAKE2,other2," "$(mtext o4.gpg | tail -n 2)"

# what no rule decides: nothing written, and said which key and how to go on
side o5 "$A" --nick a1
side t5 "$A" --nick a2
before=$(sum o5.gpg)
out=$(mrg "$MG/base.gpg" "$MG/o5.gpg" "$MG/t5.gpg" nicks.gpg); rc=$?
expect "merge: the same key changed differently on both sides, refused" 1 "$rc"
expect "merge: and A is as it was" "$before" "$(sum o5.gpg)"
contains "merge: it names the key" "$A  Alice <alice@invalid>" "$out"
contains "merge: and what each side has" "A: nickname %a1, note: main" "$out"
contains "merge: of both" "B: nickname %a2, note: main" "$out"
contains "merge: and the ancestor" "common ancestor: nickname %alice, note: main" "$out"
contains "merge: and how to decide" "git mergetool --tool=gpgnick nicks.gpg" "$out"
expect "merge: every line of that starts with [gpgnick]" "" "$(printf '%s\n' "$out" | grep -v '^\[gpgnick\] ')"
side o5 "$B" --nick ''
side t5 "$B" --note n
before=$(sum o5.gpg)
mrg "$MG/base.gpg" "$MG/o5.gpg" "$MG/t5.gpg" >/dev/null && bad "merge: deleted on one side, changed on the other, refused" ||
    ok "merge: deleted on one side, changed on the other, refused"
expect "merge: and A is as it was" "$before" "$(sum o5.gpg)"
side o5 "$B" --nick shared
side t5 "$AS" --nick shared
before=$(sum o5.gpg)
out=$(mrg "$MG/base.gpg" "$MG/o5.gpg" "$MG/t5.gpg"); rc=$?
expect "merge: a nickname that two keys would have, refused" 1 "$rc"
contains "merge: it names the nickname" "%shared" "$out"
contains "merge: and the keys" "$AS!  Alice <alice@invalid>" "$out"
expect "merge: and A is as it was, again" "$before" "$(sum o5.gpg)"

# no ancestor: an empty one, and what is in neither is not in the other's way
: >"$MG/empty"
mgn e1 key Alice >/dev/null
mgn e1 set "$B" --nick bobby >/dev/null
mgn e2 key Alice >/dev/null
mgn e2 set "$A" --nick alice >/dev/null
mrg "$MG/empty" "$MG/e1.gpg" "$MG/e2.gpg" >/dev/null; rc=$?
expect "merge: an empty ancestor, merged" 0 "$rc"
expect "merge: with what both have, A's first" "$B,bobby,
$A,alice," "$(mtext e1.gpg | grep -v '^# key')"
mgn e3 key Alice >/dev/null
mgn e3 set "$B" --nick other >/dev/null
mrg "$MG/empty" "$MG/e1.gpg" "$MG/e3.gpg" >/dev/null && bad "merge: an empty ancestor, one key two ways, refused" ||
    ok "merge: an empty ancestor, one key two ways, refused"

# every side must be signed by its own key: not unsigned, nor changed, nor unreadable
gpg -q -d "$MG/base.gpg" 2>/dev/null >"$MG/raw.txt"
gpg --batch --yes -q --trust-model always -e -r "$A" -o "$MG/unsigned.gpg" "$MG/raw.txt"
for bad_side in raw.txt unsigned.gpg; do
    before=$(sum "$bad_side")
    out=$(mrg "$MG/base.gpg" "$MG/$bad_side" "$MG/t1.gpg" nicks.gpg); rc=$?
    expect "merge: A [$bad_side] not signed, refused" 1 "$rc"
    contains "merge: and said which side and why" "nicks.gpg (A) cannot be trusted: it is not signed" "$out"
    expect "merge: and it is as it was" "$before" "$(sum "$bad_side")"
    contains "merge: B [$bad_side] not signed, refused" "nicks.gpg (B) cannot be trusted: it is not signed" \
        "$(mrg "$MG/base.gpg" "$MG/t1.gpg" "$MG/$bad_side" nicks.gpg)"
    contains "merge: the ancestor [$bad_side] not signed, refused" "nicks.gpg (common ancestor) cannot be trusted" \
        "$(mrg "$MG/$bad_side" "$MG/o1.gpg" "$MG/t1.gpg" nicks.gpg)"
done
contains "merge: a file that is not there, refused" "(A) cannot be read: no such file" \
    "$(mrg "$MG/base.gpg" "$MG/nothing" "$MG/t1.gpg" nicks.gpg)"
# plain text, signed: read and written as it is
mgn pb key Alice --plain >/dev/null
mgn pb set "$A" --nick alice --note main >/dev/null
mgn pb set "$B" --nick bob >/dev/null
cp "$MG/pb.txt" "$MG/po.txt"
cp "$MG/pb.txt" "$MG/pt.txt"
mgn po set "$B" --nick bobby >/dev/null
mgn pt set "$A" --note 'new note' >/dev/null
mrg "$MG/pb.txt" "$MG/po.txt" "$MG/pt.txt" >/dev/null; rc=$?
expect "merge: signed plain text, merged" 0 "$rc"
expect "merge: with both changes" "$A,alice,new note
$B,bobby," "$(gpg -q -d "$MG/po.txt" 2>/dev/null | grep -v '^#')"
contains "merge: and still plain text, signed" "BEGIN PGP SIGNED MESSAGE" "$(cat "$MG/po.txt")"
contains "merge: signed good" "signature:   good" "$(GPGNICK_FILE=$MG/po.gpg "$N" status 2>&1)"
sed 's/,bob,/,bab,/' "$MG/pt.txt" >"$MG/tampered.txt"
contains "merge: a changed plain text, refused" "(B) cannot be trusted: its signature is bad" \
    "$(mrg "$MG/pb.txt" "$MG/po.txt" "$MG/tampered.txt" nicks.gpg)"
# the command line
"$N" merge >/dev/null 2>&1; rc=$?
expect "merge: with no arguments, usage" 2 "$rc"
"$N" merge a b >/dev/null 2>&1; rc=$?
expect "merge: with two files, usage" 2 "$rc"
"$N" merge --bogus a b c >/dev/null 2>&1; rc=$?
expect "merge: with an option it does not have, usage" 2 "$rc"
"$N" merge -o >/dev/null 2>&1; rc=$?
expect "merge: -o without a file, usage" 2 "$rc"
"$N" show >/dev/null 2>&1; rc=$?
expect "show: with no file, usage" 2 "$rc"
# show: the text, so that git diff goes line by line
expect "show: the text the file holds" "$(gpg -q -d "$MG/base.gpg" 2>/dev/null)" "$("$N" show "$MG/base.gpg")"
expect "show: signed plain text too" "$(gpg -q -d "$MG/pb.txt" 2>/dev/null)" "$("$N" show "$MG/pb.txt")"
out=$("$N" show "$MG/raw.txt" 2>&1)
expect "show: a file that cannot be trusted says so first" "# gpgnick: cannot be trusted: it is not signed" \
    "$(printf '%s\n' "$out" | head -n 1)"
contains "show: and has its text" "$A,alice,main" "$out"
expect "show: nor is a file that is not there" "# gpgnick: cannot be read: no such file" "$("$N" show "$MG/nothing")"
GPGNICK_FILE=$T/never.gpg "$N" show "$MG/base.gpg" >/dev/null 2>&1
GPGNICK_FILE=$T/never.gpg "$N" merge --no-interactive "$MG/base.gpg" "$MG/o2.gpg" "$MG/t2.gpg" </dev/null >/dev/null 2>&1
[ ! -e "$T/never.gpg" ] && [ ! -e "$T/never.txt" ] && [ ! -e "$T/never.gpg.lock" ] && ok "show, merge: gpgnick's own file is not made" ||
    bad "show, merge: gpgnick's own file is not made"
# a file key that changed: on one side only it is taken; on both, differently, refused
mkdir -p "$T/g7" && chmod 700 "$T/g7"
for n in K1 K2 K3; do
    GNUPGHOME=$T/g7 gen --quick-gen-key "$n <$n@invalid>" ed25519 cert 1d
    fp=$(GNUPGHOME=$T/g7 gpg --with-colons --list-keys "$n" | awk -F: '$1=="fpr"{print $10; exit}')
    GNUPGHOME=$T/g7 gen --quick-add-key "$fp" cv25519 encr 1d
    GNUPGHOME=$T/g7 gen --quick-add-key "$fp" ed25519 sign 1d
    eval "F$n=$fp"
done
g7() { GNUPGHOME=$T/g7 "$@"; }
g7 env GPGNICK_FILE="$MG/kb.gpg" "$N" key K1 >/dev/null 2>&1
g7 env GPGNICK_FILE="$MG/kb.gpg" "$N" set "$A" --nick alice >/dev/null 2>&1
# a file encrypted to a key that is not in this keyring: not read, by show or by merge
out=$("$N" show "$MG/kb.gpg" 2>&1); rc=$?
expect "show: a file that cannot be read says so" "# gpgnick: cannot be read: no secret key here can decrypt it" "$out"
expect "show: and is no failure" 0 "$rc"
contains "merge: a side encrypted to a key that is not here, refused" "(B) cannot be read: no secret key here can decrypt it" \
    "$(mrg "$MG/base.gpg" "$MG/t1.gpg" "$MG/kb.gpg" nicks.gpg)"
for n in ko kt; do cp "$MG/kb.gpg" "$MG/$n.gpg"; done
g7 env GPGNICK_FILE="$MG/ko.gpg" "$N" key K2 >/dev/null 2>&1
g7 env "$N" merge --no-interactive "$MG/kb.gpg" "$MG/ko.gpg" "$MG/kt.gpg" </dev/null >/dev/null 2>&1; rc=$?
expect "merge: a file key changed on one side only, merged" 0 "$rc"
expect "merge: and that key signs it" "# key: $FK2" "$(g7 gpg -q -d "$MG/ko.gpg" 2>/dev/null | grep '^# key')"
cp "$MG/kb.gpg" "$MG/ko.gpg"
g7 env GPGNICK_FILE="$MG/ko.gpg" "$N" key K2 >/dev/null 2>&1
g7 env GPGNICK_FILE="$MG/kt.gpg" "$N" key K3 >/dev/null 2>&1
before=$(sum ko.gpg)
out=$(g7 env "$N" merge --no-interactive "$MG/kb.gpg" "$MG/ko.gpg" "$MG/kt.gpg" </dev/null 2>&1); rc=$?
expect "merge: a file key changed differently on both sides, refused" 1 "$rc"
contains "merge: it names both keys" "A names $FK2, B names $FK3" "$out"
expect "merge: and A is as it was, a last time" "$before" "$(sum ko.gpg)"

# with no terminal: not asked, whatever is the default, and --interactive refused
if command -v setsid >/dev/null 2>&1; then
    nt() { setsid -w "$@" </dev/null; }
    side o6 "$A" --nick a1
    side t6 "$A" --nick a2
    before=$(sum o6.gpg)
    out=$(nt "$N" merge "$MG/base.gpg" "$MG/o6.gpg" "$MG/t6.gpg" nicks.gpg 2>&1); rc=$?
    expect "merge: with no terminal, a conflict fails" 1 "$rc"
    contains "merge: and says so" "nothing was merged" "$out"
    expect "merge: and leaves A as it was" "$before" "$(sum o6.gpg)"
    nt "$N" merge "$MG/base.gpg" "$MG/o1.gpg" "$MG/t1.gpg" >/dev/null 2>&1; rc=$?
    expect "merge: with no terminal, what merges by rule does" 0 "$rc"
    out=$(nt "$N" merge --interactive "$MG/base.gpg" "$MG/o6.gpg" "$MG/t6.gpg" 2>&1); rc=$?
    expect "merge: --interactive with no terminal fails" 1 "$rc"
    contains "merge: and says why" "needs a terminal" "$out"
fi

# asked on a terminal, one conflict at a time
if script --version 2>/dev/null | grep -q util-linux; then
    k() { sleep 0.4; printf "$1"; }
    # from a directory of its own: gpgnick keeps a private copy for an editor outside the current directory
    mkdir -p "$MG/work"
    mtui() { timeout 60 script -qefc "stty rows 30 cols 100; cd $MG/work && $*" /dev/null >"$MG/tui.out" 2>&1; }
    plain_out() { sed "s/$(printf '\033')\[[0-9;?]*[a-zA-Z]//g; s/$(printf '\r')//g" "$MG/tui.out"; }
    mkconf() { side o7 "$A" --nick a1; side t7 "$A" --nick a2; }
    mkconf
    { sleep 1.5; k '\r'; k '\033[B'; k '\r'; sleep 1.5; } | mtui "$N" merge --interactive "$MG/base.gpg" "$MG/o7.gpg" "$MG/t7.gpg" nicks.gpg
    contains "merge: asked about the key, the two sides shown" "A: nickname %a1, note: main" "$(plain_out)"
    contains "merge: and the ancestor, and the key" "common ancestor: nickname %alice, note: main" "$(plain_out)"
    contains "merge: B taken" "$A,a2,main" "$(mtext o7.gpg)"
    contains "merge: and signed good" "signature:   good" "$(GPGNICK_FILE=$MG/o7.gpg "$N" status 2>&1)"
    mkconf
    { sleep 1.5; k '\r'; k '\r'; sleep 1.5; } | mtui "$N" merge --interactive "$MG/base.gpg" "$MG/o7.gpg" "$MG/t7.gpg" nicks.gpg
    contains "merge: A taken" "$A,a1,main" "$(mtext o7.gpg)"
    mkconf
    { sleep 1.5; k '\r'; k '\033[B'; k '\033[B'; k '\r'; k '\025bad nick\r'; k '\025mine\r'; k '\025my note\r'; sleep 1.5; } |
        mtui "$N" merge --interactive "$MG/base.gpg" "$MG/o7.gpg" "$MG/t7.gpg" nicks.gpg
    contains "merge: a nickname typed in" "$A,mine,my note" "$(mtext o7.gpg)"
    contains "merge: one that cannot be a nickname is explained" "a nickname is letters" "$(plain_out)"
    mkconf
    { sleep 1.5; k '\r'; k '\033[B'; k '\033[B'; k '\r'; k '\025bob\r'; k '\025mine\r'; k '\025\r'; sleep 1.5; } |
        mtui "$N" merge --interactive "$MG/base.gpg" "$MG/o7.gpg" "$MG/t7.gpg" nicks.gpg
    contains "merge: a nickname that is another key's is refused" "bob is already the nickname of $B" "$(plain_out)"
    contains "merge: and the entry cleared by an empty one" "$A,mine," "$(mtext o7.gpg)"
    mkconf
    before=$(sum o7.gpg)
    { sleep 1.5; k '\r'; k '\033[B'; k '\033[B'; k '\033[B'; k '\r'; sleep 1.5; } |
        mtui "$N" merge --interactive "$MG/base.gpg" "$MG/o7.gpg" "$MG/t7.gpg" nicks.gpg; rc=$?
    expect "merge: given up, it fails" 1 "$rc"
    expect "merge: and A is as it was" "$before" "$(sum o7.gpg)"
    mkconf
    before=$(sum o7.gpg)
    { sleep 1.5; k '\r'; k '\033'; sleep 1.5; } | mtui "$N" merge --interactive "$MG/base.gpg" "$MG/o7.gpg" "$MG/t7.gpg" nicks.gpg; rc=$?
    expect "merge: Esc gives up too" 1 "$rc"
    expect "merge: and A is as it was, again" "$before" "$(sum o7.gpg)"
    # the same nickname on two keys, each changed on one side
    side o7 "$B" --nick shared
    side t7 "$AS" --nick shared
    { sleep 1.5; k '\r'; k '\033[B'; k '\r'; k 'bobnew\r'; sleep 1.5; } |
        mtui "$N" merge --interactive "$MG/base.gpg" "$MG/o7.gpg" "$MG/t7.gpg" nicks.gpg; rc=$?
    expect "merge: a duplicate nickname, asked about, merged" 0 "$rc"
    expect "merge: one key keeps it, the other has a new one" "$B,bobnew,
$AS!,shared," "$(mtext o7.gpg | grep -v "^#" | tail -n 2)"
    # the file's key, changed differently on both sides
    cp "$MG/kb.gpg" "$MG/ko.gpg"
    g7 env GPGNICK_FILE="$MG/ko.gpg" "$N" key K2 >/dev/null 2>&1
    { sleep 1.5; k '\r'; k '\033[B'; k '\r'; sleep 1.5; } |
        mtui env GNUPGHOME="$T/g7" "$N" merge --interactive "$MG/kb.gpg" "$MG/ko.gpg" "$MG/kt.gpg" nicks.gpg
    contains "merge: asked which key, both shown" "B: $FK3  K3 <K3@invalid>" "$(plain_out)"
    expect "merge: and the one taken signs it" "# key: $FK3" "$(g7 gpg -q -d "$MG/ko.gpg" 2>/dev/null | grep '^# key')"
    # the conflicts decided in an editor: a fake one, which notes the file it is given and where, then does what the
    # test says (its action, in ED_DIR/act, with the file as $1 and the number of the run as $n)
    cat >"$MG/ed.sh" <<'EOT'
#!/bin/sh
n=$(cat "$ED_DIR/n" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >"$ED_DIR/n"
printf '%s\n' "$1" >"$ED_DIR/path.$n"
ls -ld "$(dirname "$1")" >"$ED_DIR/mode.$n"
cp "$1" "$ED_DIR/given.$n"
. "$ED_DIR/act"
EOT
    # blk.sh FILE [LINE]...: the first block of conflict markers in FILE, the markers too, replaced by the LINEs
    cat >"$MG/blk.sh" <<'EOT'
#!/bin/sh
f=$1
shift
BLK=$(printf '%s\n' "$@") awk '/^<<<<<<< / && !done { if (ENVIRON["BLK"] != "") print ENVIRON["BLK"]; done = 1; skip = 1; next }
    skip && /^>>>>>>> / { skip = 0; next } !skip' "$f" >"$f.new" && mv "$f.new" "$f"
EOT
    chmod +x "$MG/ed.sh" "$MG/blk.sh"
    # edact NAME: the fake editor's notes go to $MG/NAME, and what it does is read from standard input
    edact() { rm -rf "${MG:?}/$1"; mkdir -p "$MG/$1"; cat >"$MG/$1/act"; }
    # edmrg NAME COMMAND...: COMMAND, a gpgnick merge, on the terminal with that fake editor
    edmrg() { _e=$1; shift; mtui env ED_DIR="$MG/$_e" GIT_EDITOR="$MG/ed.sh" "$@"; }
    # tmpcheck NAME N LABEL: the directory the editor was given is private, outside the repository, and gone
    tmpcheck() {
        _p=$(cat "$MG/$1/path.$2")
        contains "$3: the copy is in a private directory" "drwx------" "$(cat "$MG/$1/mode.$2")"
        case $_p in "$MG/work"/* | "$repo"/*) bad "$3: and not where gpgnick ran, nor in its repository" "$_p" ;; *) ok "$3: and not where gpgnick ran, nor in its repository" ;; esac
        [ ! -e "$(dirname "$_p")" ] && ok "$3: and gone afterwards" || bad "$3: and gone afterwards" "$(dirname "$_p") is there"
    }
    mkdir -p "$MG/xdg" "$MG/tmpd" "$MG/cwd/t"
    chmod 700 "$MG/xdg"
    # shellcheck disable=SC2086  # the words of a command line
    ED_MRG="$N merge --interactive $MG/base.gpg $MG/o7.gpg $MG/t7.gpg nicks.gpg"
    # decided in the editor: asked how first; the file as git writes a conflict; the edit is the result
    mkconf
    edact t1 <<EOT
sh $MG/blk.sh "\$1" "$A,edited,by hand"
EOT
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; } | edmrg t1 env XDG_RUNTIME_DIR="$MG/xdg" $ED_MRG; rc=$?
    expect "merge: an editor, the conflict decided there, merged" 0 "$rc"
    contains "merge: asked first how to decide" "1 conflict. How should they be decided?" "$(plain_out)"
    expect "merge: the value is as edited" "# key: $A
$A,edited,by hand
$B,bob,
$AS!,sigkey," "$(mtext o7.gpg)"
    contains "merge: and signed good" "signature:   good" "$(GPGNICK_FILE=$MG/o7.gpg "$N" status 2>&1)"
    contains "merge: the editor is given a comment first" "# gpgnick: merging nicks.gpg" "$(head -n 1 "$MG/t1/given.1")"
    expect "merge: no line before the first of the file is anything but a comment" "" "$(sed -n '1,/^# key:/p' "$MG/t1/given.1" | grep -v '^#')"
    expect "merge: the conflict as git writes it, with the ancestor" "# key: $A
<<<<<<< A
$A,a1,main
||||||| common ancestor
$A,alice,main
=======
$A,a2,main
>>>>>>> B
$B,bob,
$AS!,sigkey," "$(sed -n '/^# key:/,$p' "$MG/t1/given.1")"
    case $(cat "$MG/t1/path.1") in "$MG/xdg"/gpgnick-merge.*/nicks-merge.txt) ok "merge: in \$XDG_RUNTIME_DIR first" ;; *) bad "merge: in \$XDG_RUNTIME_DIR first" "$(cat "$MG/t1/path.1")" ;; esac
    tmpcheck t1 1 "merge"
    # markers left in: said, with the line; asked what now; given up
    mkconf
    before=$(sum o7.gpg)
    edact t2 <<'EOT'
echo "# touched" >>"$1"
EOT
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; k '\033[B'; k '\033[B'; k '\r'; sleep 1.5; } | edmrg t2 $ED_MRG; rc=$?
    expect "merge: markers left in the file, given up, fails" 1 "$rc"
    expect "merge: and A is as it was" "$before" "$(sum o7.gpg)"
    contains "merge: the line of the marker is said" "line $(grep -n '^<<<<<<< A$' "$MG/t2/given.1" | cut -d: -f1): a conflict marker is still here" "$(plain_out)"
    contains "merge: and asked what now" "What now?" "$(plain_out)"
    expect "merge: the editor was run once" 1 "$(cat "$MG/t2/n")"
    tmpcheck t2 1 "merge, given up"
    # a nickname that cannot be one and one that is another key's: said; edited again, with what is wrong noted; merged
    mkconf
    edact t3 <<EOT
if [ \$n = 1 ]; then
    sh $MG/blk.sh "\$1" "$A,bad nick,x"
    sed -i "s/^$B,bob,/$B,sigkey,/" "\$1"
else
    sed -i "s/,bad nick,x/,okay,x/; s/^$B,sigkey,/$B,bob,/" "\$1"
fi
EOT
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; k '\r'; sleep 1.5; } | edmrg t3 env -u XDG_RUNTIME_DIR TMPDIR="$MG/tmpd" $ED_MRG; rc=$?
    expect "merge: faults in the edit, edited again, merged" 0 "$rc"
    contains "merge: a nickname that cannot be one is said" "bad nick cannot be a nickname: a nickname is letters" "$(plain_out)"
    contains "merge: and a nickname on two keys" "the nickname sigkey is also on line" "$(plain_out)"
    expect "merge: the second edit is given the faults, each above its line" "$A,bad nick,x" \
        "$(grep -A1 '^# problem: bad nick cannot' "$MG/t3/given.2" | tail -n 1)"
    expect "merge: and what it fixed is the result" "# key: $A
$A,okay,x
$B,bob,
$AS!,sigkey," "$(mtext o7.gpg)"
    case $(cat "$MG/t3/path.2") in "$MG/tmpd"/gpgnick-merge.*/nicks-merge.txt) ok "merge: in \$TMPDIR without \$XDG_RUNTIME_DIR" ;; *) bad "merge: in \$TMPDIR without \$XDG_RUNTIME_DIR" "$(cat "$MG/t3/path.2")" ;; esac
    expect "merge: the same file both times" "$(cat "$MG/t3/path.1")" "$(cat "$MG/t3/path.2")"
    tmpcheck t3 2 "merge, edited again"
    # more faults: lines that are not lines, a tab, the key of one that has no secret part here; given up
    mkconf
    before=$(sum o7.gpg)
    edact t4 <<EOT
sh $MG/blk.sh "\$1" "$A,fine,x"
printf 'nonsense\nZZZ,x,y\n%s,tab,a\tb\n' "$FAKE1" >>"\$1"
sed -i "s/^# key: .*/# key: $B/" "\$1"
EOT
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; k '\033[B'; k '\033[B'; k '\r'; sleep 1.5; } | edmrg t4 $ED_MRG; rc=$?
    expect "merge: more faults, given up, fails" 1 "$rc"
    contains "merge: a line that is not ID,NICK,NOTE" ": not ID,NICK,NOTE" "$(plain_out)"
    contains "merge: an ID that is not a fingerprint" "ZZZ is not a fingerprint" "$(plain_out)"
    contains "merge: a control character" "it has a control character" "$(plain_out)"
    contains "merge: a key that cannot be used" "$B is not a key whose secret part is here and that can sign and encrypt" "$(plain_out)"
    expect "merge: and A is as it was, still" "$before" "$(sum o7.gpg)"
    tmpcheck t4 1 "merge, faults and given up"
    # the file left as it was gives up; so does an empty one; the directory is not in the current directory
    mkconf
    before=$(sum o7.gpg)
    edact t5 <<'EOT'
true
EOT
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; } | edmrg t5 env -u XDG_RUNTIME_DIR TMPDIR="$MG/cwd/t" $ED_MRG; rc=$?
    expect "merge: the file left as it was, given up, fails" 1 "$rc"
    contains "merge: and said" "as it was, or empty: given up" "$(plain_out)"
    expect "merge: and A is as it was, once more" "$before" "$(sum o7.gpg)"
    tmpcheck t5 1 "merge, unchanged"
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; } | mtui cd "$MG/cwd" '&&' env ED_DIR="$MG/t5" GIT_EDITOR="$MG/ed.sh" \
        env -u XDG_RUNTIME_DIR TMPDIR="$MG/cwd/t" $ED_MRG
    case $(cat "$MG/t5/path.2") in /tmp/gpgnick-merge.*/nicks-merge.txt) ok "merge: not in a directory inside the current one" ;; *) bad "merge: not in a directory inside the current one" "$(cat "$MG/t5/path.2")" ;; esac
    edact t5 <<'EOT'
: >"$1"
EOT
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; } | edmrg t5 $ED_MRG; rc=$?
    expect "merge: an empty file, given up, fails" 1 "$rc"
    expect "merge: and A is as it was, twice more" "$before" "$(sum o7.gpg)"
    # after an error, to decide one by one instead
    mkconf
    edact t6 <<'EOT'
echo "# touched" >>"$1"
EOT
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; k '\033[B'; k '\r'; k '\033[B'; k '\r'; sleep 1.5; } | edmrg t6 $ED_MRG; rc=$?
    expect "merge: one by one instead, after an error, merged" 0 "$rc"
    contains "merge: with what was chosen one by one" "$A,a2,main" "$(mtext o7.gpg)"
    tmpcheck t6 1 "merge, one by one instead"
    # Ctrl-C while the editor runs: A as it was, the directory gone
    mkconf
    before=$(sum o7.gpg)
    edact t7 <<'EOT'
sleep 30
EOT
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; printf '\003'; sleep 2; } | edmrg t7 $ED_MRG
    sleep 1
    expect "merge: Ctrl-C in the editor, A is as it was" "$before" "$(sum o7.gpg)"
    tmpcheck t7 1 "merge, Ctrl-C"
    # which editor: GIT_EDITOR, before VISUAL and EDITOR; without git's word, VISUAL, then EDITOR
    for _x in git visual editor; do printf '#!/bin/sh\necho %s >>"$PREC"\n' "$_x" >"$MG/e-$_x"; chmod +x "$MG/e-$_x"; done
    echo ': >"$1"' >>"$MG/e-git"
    mkdir -p "$MG/nogit"
    printf '#!/bin/sh\nexit 1\n' >"$MG/nogit/git"
    chmod +x "$MG/nogit/git"
    : >"$MG/prec"
    mkconf
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; } | mtui env PREC="$MG/prec" GIT_EDITOR="$MG/e-git" VISUAL="$MG/e-visual" EDITOR="$MG/e-editor" $ED_MRG
    expect "merge: GIT_EDITOR, before VISUAL and EDITOR" "git" "$(cat "$MG/prec")"
    : >"$MG/prec"
    mkconf
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; } | mtui env -u GIT_EDITOR PREC="$MG/prec" PATH="$MG/nogit:$PATH" VISUAL="$MG/e-visual" EDITOR="$MG/e-editor" $ED_MRG
    expect "merge: with git not saying, VISUAL before EDITOR" "visual" "$(cat "$MG/prec")"
    : >"$MG/prec"
    mkconf
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; } | mtui env -u GIT_EDITOR -u VISUAL PREC="$MG/prec" PATH="$MG/nogit:$PATH" EDITOR="$MG/e-editor" $ED_MRG
    expect "merge: then EDITOR" "editor" "$(cat "$MG/prec")"
    # a nickname that two keys would have, in one block; decided there
    side o7 "$B" --nick shared
    side t7 "$AS" --nick shared
    edact t8 <<EOT
sh $MG/blk.sh "\$1" "$B,bobnew," "$AS!,shared,"
EOT
    # shellcheck disable=SC2086
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; } | edmrg t8 $ED_MRG; rc=$?
    expect "merge: a duplicate nickname decided in the editor, merged" 0 "$rc"
    expect "merge: both keys' lines in one block" "<<<<<<< same nickname
$B,shared,
$AS!,shared,
>>>>>>> same nickname" "$(sed -n '/^<<<<<<</,/^>>>>>>>/p' "$MG/t8/given.1")"
    expect "merge: as edited" "# key: $A
$A,alice,main
$B,bobnew,
$AS!,shared," "$(mtext o7.gpg)"
    # the file's key in conflict, in a block of its own; decided there
    cp "$MG/kb.gpg" "$MG/ko.gpg"
    g7 env GPGNICK_FILE="$MG/ko.gpg" "$N" key K2 >/dev/null 2>&1
    edact t9 <<EOT
sh $MG/blk.sh "\$1" "# key: $FK3"
EOT
    { sleep 1.5; k '\033[B'; k '\r'; sleep 1.5; } |
        edmrg t9 env GNUPGHOME="$T/g7" "$N" merge --interactive "$MG/kb.gpg" "$MG/ko.gpg" "$MG/kt.gpg" nicks.gpg
    expect "merge: the key's conflict as a block around the line" "<<<<<<< A
# key: $FK2
||||||| common ancestor
# key: $FK1
=======
# key: $FK3
>>>>>>> B" "$(sed -n '/^<<<<<<</,/^>>>>>>>/p' "$MG/t9/given.1")"
    expect "merge: and the key chosen there signs it" "# key: $FK3" "$(g7 gpg -q -d "$MG/ko.gpg" 2>/dev/null | grep '^# key')"
fi

# git: two clones that each change a key, a merge by the driver, a conflict, and git mergetool
if command -v git >/dev/null 2>&1 && command -v setsid >/dev/null 2>&1; then
    G=$T/git
    mkdir -p "$G" "$T/githome"
    GE="env HOME=$T/githome GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t"
    gt() { $GE git "$@"; }
    # no terminal for what git runs, so that the driver is not asked to ask
    # shellcheck disable=SC2086  # $GE is a command and its arguments
    gnt() { setsid -w $GE git "$@" </dev/null; }
    gset() { _c=$1; shift; GPGNICK_FILE=$G/$_c/nicks.gpg "$N" set "$@" >/dev/null 2>&1; gt -C "$G/$_c" commit -q -a -m "$*"; }
    cfg() {
        gt -C "$G/$1" config merge.gpgnick.driver "$N merge %O %A %B %P"
        gt -C "$G/$1" config diff.gpgnick.textconv "$N show"
        gt -C "$G/$1" config mergetool.gpgnick.cmd "$N merge --interactive -o \"\$MERGED\" \"\$BASE\" \"\$LOCAL\" \"\$REMOTE\""
        gt -C "$G/$1" config mergetool.gpgnick.trustExitCode true
        gt -C "$G/$1" config mergetool.keepBackup false
    }
    gt init -q --bare "$G/origin.git" 2>/dev/null
    gt -C "$G/origin.git" symbolic-ref HEAD refs/heads/main
    gt clone -q "$G/origin.git" "$G/c1" 2>/dev/null
    gt -C "$G/c1" checkout -q -B main
    cp "$MG/base.gpg" "$G/c1/nicks.gpg"
    echo 'nicks.gpg merge=gpgnick diff=gpgnick' >"$G/c1/.gitattributes"
    cfg c1
    gt -C "$G/c1" add -A
    gt -C "$G/c1" commit -q -m base
    gt -C "$G/c1" push -q -u origin main 2>/dev/null
    gt clone -q "$G/origin.git" "$G/c2" 2>/dev/null
    cfg c2
    gshow() { GPGNICK_FILE=$G/$1/nicks.gpg "$N" show "$G/$1/nicks.gpg"; }
    # git diff shows a change of a nickname as a line of text
    GPGNICK_FILE=$G/c1/nicks.gpg "$N" set "$B" --nick bobby >/dev/null 2>&1
    out=$(gt -C "$G/c1" diff)
    contains "git: diff shows the old line" "-$B,bob," "$out"
    contains "git: and the new one" "+$B,bobby," "$out"
    gt -C "$G/c1" commit -q -a -m "bob"
    gt -C "$G/c1" push -q origin main 2>/dev/null
    # a pull --rebase: the other clone changed another key
    gset c2 "$A" --note cc
    out=$(gnt -C "$G/c2" pull --rebase 2>&1); rc=$?
    expect "git: pull --rebase, each clone changed another key, merged" 0 "$rc"
    contains "git: with the other's change" "$B,bobby," "$(gshow c2)"
    contains "git: and its own" "$A,alice,cc" "$(gshow c2)"
    contains "git: signed good" "signature:   good" "$(GPGNICK_FILE=$G/c2/nicks.gpg "$N" status 2>&1)"
    gt -C "$G/c2" push -q origin main 2>/dev/null
    # a plain merge
    gt -C "$G/c1" pull -q --rebase 2>/dev/null
    gset c1 "$AS" --nick s1
    gt -C "$G/c1" push -q origin main 2>/dev/null
    gset c2 "$B" --note bb
    out=$(gnt -C "$G/c2" pull --no-rebase --no-edit 2>&1); rc=$?
    expect "git: pull, merged" 0 "$rc"
    expect "git: with a merge commit" 1 "$(gt -C "$G/c2" log --merges --format=%H | wc -l | tr -d ' ')"
    contains "git: and the other's change" "$AS!,s1," "$(gshow c2)"
    contains "git: and its own" "$B,bobby,bb" "$(gshow c2)"
    gt -C "$G/c2" push -q origin main 2>/dev/null
    # a conflict, with no terminal: git says so, and the file is still a good one
    gt -C "$G/c1" pull -q --rebase 2>/dev/null
    gset c1 "$A" --nick a1
    gt -C "$G/c1" push -q origin main 2>/dev/null
    gset c2 "$A" --nick a2
    out=$(gnt -C "$G/c2" pull --rebase 2>&1); rc=$?
    expect "git: the same key changed differently, pull --rebase fails" 1 "$rc"
    contains "git: and reports the conflict" "CONFLICT" "$out"
    contains "git: gpgnick says which key" "$A  Alice <alice@invalid>" "$out"
    contains "git: and how to go on" "git mergetool --tool=gpgnick nicks.gpg" "$out"
    expect "git: the file is unmerged" "UU nicks.gpg" "$(gt -C "$G/c2" status --short | grep nicks)"
    contains "git: the file in the clone is still signed good" "signature:   good" \
        "$(GPGNICK_FILE=$G/c2/nicks.gpg "$N" status 2>&1)"
    expect "git: and gives gpgnick no warning" "" "$(GPGNICK_FILE=$G/c2/nicks.gpg "$N" list 2>&1 >/dev/null)"
    if script --version 2>/dev/null | grep -q util-linux; then
        # git mergetool decides it, on the terminal: B, the commit being applied
        { sleep 2; k '\r'; k '\033[B'; k '\r'; sleep 2; } |
            timeout 60 script -qefc "cd $G/c2 && stty rows 30 cols 100 && $GE git mergetool --tool=gpgnick -y" /dev/null \
                >"$MG/tui.out" 2>&1; rc=$?
        expect "git: mergetool, resolved" 0 "$rc"
        contains "git: it asked about the key" "the two sides changed this key differently" "$(plain_out)"
        contains "git: and took the side chosen" "$A,a2,cc" "$(gshow c2)"
        expect "git: the file is resolved" "M  nicks.gpg" "$(gt -C "$G/c2" status --short | grep nicks)"
        gt -C "$G/c2" -c core.editor=true rebase --continue >/dev/null 2>&1; rc=$?
        expect "git: rebase --continue, done" 0 "$rc"
        expect "git: no backup of the file is left" "" "$(find "$G/c2" -maxdepth 1 \( -name '*.orig' -o -name '*.tmp' \))"
        gt -C "$G/c2" push -q origin main 2>/dev/null
        # a pull on a terminal: the driver asks, though git gives it no input
        gt -C "$G/c1" pull -q --rebase 2>/dev/null
        gset c1 "$B" --note x1
        gt -C "$G/c1" push -q origin main 2>/dev/null
        gset c2 "$B" --note x2
        { sleep 2; k '\r'; k '\r'; sleep 2; } |
            timeout 60 script -qefc "cd $G/c2 && stty rows 30 cols 100 && $GE GIT_MERGE_AUTOEDIT=no git pull --no-rebase" /dev/null \
                >"$MG/tui.out" 2>&1; rc=$?
        expect "git: pull on a terminal, the driver asks, merged" 0 "$rc"
        contains "git: it asked" "the two sides changed this key differently" "$(plain_out)"
        contains "git: and took A" "$B,bobby,x2" "$(gshow c2)"
        # git mergetool, decided in the editor: the plain text is never in the working tree
        gt -C "$G/c2" push -q origin main 2>/dev/null
        gt -C "$G/c1" pull -q --rebase 2>/dev/null
        gset c1 "$B" --nick b1
        gt -C "$G/c1" push -q origin main 2>/dev/null
        gset c2 "$B" --nick b2
        gnt -C "$G/c2" pull --rebase >/dev/null 2>&1
        mkdir -p "$G/c2/scratch"
        edact e2e <<EOT
sh $MG/blk.sh "\$1" "$B,edited,in the editor"
EOT
        { sleep 2; k '\033[B'; k '\r'; sleep 2; } |
            timeout 60 script -qefc "cd $G/c2 && stty rows 30 cols 100 && $GE env -u XDG_RUNTIME_DIR TMPDIR=$G/c2/scratch ED_DIR=$MG/e2e GIT_EDITOR=$MG/ed.sh git mergetool --tool=gpgnick -y" /dev/null \
                >"$MG/tui.out" 2>&1; rc=$?
        expect "git: mergetool, decided in the editor, resolved" 0 "$rc"
        contains "git: it was asked how" "How should they be decided?" "$(plain_out)"
        contains "git: and has what was edited" "$B,edited,in the editor" "$(gshow c2)"
        expect "git: the file is resolved, again" "M  nicks.gpg" "$(gt -C "$G/c2" status --short | grep nicks)"
        case $(cat "$MG/e2e/path.1") in "$G/c2"/*) bad "git: the editor's copy is outside the repository" "$(cat "$MG/e2e/path.1")" ;; /tmp/gpgnick-merge.*) ok "git: the editor's copy is outside the repository" ;; *) bad "git: the editor's copy is outside the repository" "$(cat "$MG/e2e/path.1")" ;; esac
        [ ! -e "$(dirname "$(cat "$MG/e2e/path.1")")" ] && ok "git: and gone afterwards" || bad "git: and gone afterwards"
        expect "git: no plain text of the file is in the working tree" "" "$(grep -rl 'ID,NICK,NOTE' "$G/c2" --exclude-dir=.git)"
        gt -C "$G/c2" -c core.editor=true rebase --continue >/dev/null 2>&1; rc=$?
        expect "git: rebase --continue, done, again" 0 "$rc"
    fi
    expect "git, show, merge: gpgnick's own file is as it was" "$own" "$(cksum <"$GPGNICK_FILE")"
fi

# --- the editor, through a pseudo-terminal
if script --version 2>/dev/null | grep -q util-linux; then
    k() { sleep 0.4; printf "$1"; }
    tui() { timeout 30 script -qefc "stty rows 30 cols 140; $N" /dev/null >"$T/tui.out" 2>&1; }
    # rows: sec Alice, ssb enc, ssb sig, pub Bob
    { sleep 1; k '\033[B'; k '\033[C'; k '\025first\r'; k '\033[C'; k ' second\r'; k '\033[B'; k '\033[D'
      k 'XXX\003'; k '\033[B'; k '\033[D'; k '\025bobby\r'; k '\r'; sleep 1; } | tui
    out=$("$N" list)
    contains "editor: a note, edited twice (filled in the second time)" "first second" "$out"
    expect "editor: Ctrl-C leaves a field as it was" "$AS!" "$("$N" resolve sig 2>&1)"
    expect "editor: a nickname" "$B" "$("$N" resolve bobby 2>&1)"
    contains "editor: the terminal is given back" "$(printf '\033[?1049l')" "$(cat "$T/tui.out")"
    contains "editor: the column labels over the list" "│ $HEAD" "$(sed "s/$(printf '\033')\[[0-9;?]*[a-zA-Z]//g" "$T/tui.out")"
    # another gpgnick in this directory: a banner at the top says so
    { sleep 1; k '\033'; sleep 0.5; } | (cd "$T/newer" && tui)
    contains "editor: a banner for the gpgnick here" "ℹ" "$(cat "$T/tui.out")"
    contains "editor: and which one is here" "not ./gpgnick here (" "$(cat "$T/tui.out")"
    contains "editor: the banner in a box" "│ ℹ  " "$(sed "s/$(printf '\033')\[[0-9;?]*[a-zA-Z]//g" "$T/tui.out")"
    lacks "editor: with no line on how to switch" "To switch" "$(cat "$T/tui.out")"
    contains "editor: and, with room, where the one running is" "/bin/gpgnick), not ./gpgnick here (" \
        "$(cat "$T/tui.out")"
    contains "editor: a line is cleared before it is written, not after" "$(printf '\033[1;1H\033[K')" \
        "$(cat "$T/tui.out")"
    # a file that cannot be trusted: a yellow banner says why
    { sleep 1; k '\033'; sleep 0.5; } |
        timeout 30 script -qefc "stty rows 30 cols 140; GPGNICK_FILE=$T/c.gpg $N" /dev/null >"$T/tui.out" 2>&1
    contains "editor: a banner when the file cannot be trusted" "│ ⚠  $T/c.txt cannot be trusted: the key it is signed with" \
        "$(sed "s/$(printf '\033')\[[0-9;?]*[a-zA-Z]//g" "$T/tui.out")"
    # an encrypted file whose key is gone: unlocked this time with a key file, in a keyring that goes after
    { sleep 2; k '\r'; sleep 0.5; k "$T/carol.asc\r"; sleep 3; k '\033'; sleep 1; } |
        timeout 30 script -qefc "stty rows 30 cols 140; TMPDIR=$T GPGNICK_FILE=$T/lost.gpg $N" /dev/null >"$T/tui.out" 2>&1
    contains "editor: a file whose key is gone, unlocked with a key file" "unlocked with $T/carol.asc, this time only" \
        "$(cat "$T/tui.out")"
    contains "editor: and read" "%carols" "$(cat "$T/tui.out")"
    [ -z "$(ls -d "$T"/gpgnick-home.* 2>/dev/null)" ] && ok "editor: the keyring it was unlocked in is gone" ||
        bad "editor: the keyring it was unlocked in is gone"
    { sleep 2; k '\r'; sleep 0.5; k "$T/msg\r"; sleep 2; } |
        timeout 30 script -qefc "stty rows 30 cols 140; TMPDIR=$T GPGNICK_FILE=$T/lost.gpg $N" /dev/null >"$T/tui.out" 2>&1
    contains "editor: with no key file that can, says what can be done" "delete $T/lost.gpg yourself" "$(cat "$T/tui.out")"
    # narrow: a key's nickname and note on a line of their own, and the keys in fewer words
    { sleep 1; k '\033'; sleep 0.5; } |
        timeout 30 script -qefc "stty rows 30 cols 80; NO_COLOR=1 $N" /dev/null >"$T/tui.out" 2>&1
    contains "editor: narrow, a nickname and note on a line of their own" "$(printf '\033[K')│           %enc" \
        "$(cat "$T/tui.out")"
    contains "editor: narrow, the labels over a key's line" "$(printf '\033[K')│ ${HEAD%Nickname*}" "$(cat "$T/tui.out")"
    contains "editor: and over its nickname and note" "$(printf '\033[K')│           Nickname       Note" \
        "$(cat "$T/tui.out")"
    contains "editor: narrow, the keys in fewer words" "↑↓ move" "$(cat "$T/tui.out")"
    contains "editor: the list in a box" "$(printf '\033[K')└──" "$(cat "$T/tui.out")"
    contains "editor: the details in a box" "$(printf '\033[K')│ note: " "$(cat "$T/tui.out")"
    # one line a key, without Created, until Created fits too; on two lines without Created where the key's own line
    # has no room for it
    { sleep 1; k '\033'; sleep 0.5; } |
        timeout 30 script -qefc "stty rows 30 cols 95; NO_COLOR=1 $N" /dev/null >"$T/tui.out" 2>&1
    contains "editor: 95 columns, one line a key without Created" \
        "$(printf '\033[K')│   Type  Algorithm Key ID            Expires     Usage  Nickname       Note" "$(cat "$T/tui.out")"
    lacks "editor: 95 columns, no Created" "Created" "$(cat "$T/tui.out")"
    { sleep 1; k '\033'; sleep 0.5; } |
        timeout 30 script -qefc "stty rows 30 cols 60; NO_COLOR=1 $N" /dev/null >"$T/tui.out" 2>&1
    contains "editor: 60 columns, two lines without Created" \
        "$(printf '\033[K')│   Type  Algorithm Key ID            Expires     Usage  " "$(cat "$T/tui.out")"
    lacks "editor: 60 columns, no Created" "Created" "$(cat "$T/tui.out")"
    contains "editor: 60 columns, the nickname on a line of its own" "$(printf '\033[K')│           %enc" \
        "$(cat "$T/tui.out")"
    # a note too long for its place: cut with … in the list, and in the details wrapped on at most 3 lines, the last
    # ending in …; the box's side after a … goes in its column by itself
    long=$(seq -s ' word' 1 60)
    "$N" set %sig --note "$long" 2>/dev/null
    { sleep 1; k '\033[B'; k '\033[B'; sleep 0.5; k '\033'; sleep 0.5; } |
        timeout 30 script -qefc "stty rows 30 cols 60; NO_COLOR=1 $N" /dev/null >"$T/tui.out" 2>&1
    contains "editor: a cut line ends in …, the box's side in its column" "… $(printf '\033[60G')│" "$(cat "$T/tui.out")"
    contains "editor: the details wrap the note" "│ note: 1 word2 word3" "$(cat "$T/tui.out")"
    lacks "editor: on 3 lines, not all of it" "word60" "$(cat "$T/tui.out")"
    expect "editor: and the list and the details both cut it" 2 \
        "$(sed "s/$(printf '\033')\[[0-9;?]*[a-zA-Z]/\n/g" "$T/tui.out" | grep -c 'word.*… $')"
    "$N" set %sig --note fixed 2>/dev/null
    # small: the labels stay at the top of the list, written once, while the list scrolls under them (the list has three
    # lines, the key last selected on the last of them)
    { sleep 1; k '\033[B'; k '\033[B'; k '\033[B'; k '\033[B'; k '\033'; sleep 0.5; } |
        timeout 30 script -qefc "stty rows 12 cols 140; NO_COLOR=1 $N" /dev/null >"$T/tui.out" 2>&1
    expect "editor: small, the labels are written once" 1 "$(grep -ao 'Algorithm Key ID' "$T/tui.out" | wc -l | tr -d ' ')"
    contains "editor: on the first line in the list's box" "$(printf '\033[3;1H\033[K')│ $HEAD" "$(cat "$T/tui.out")"
    contains "editor: and the selected key under them, scrolled to" "$(printf '\033[6;1H\033[K')│ » pub" "$(cat "$T/tui.out")"
    # Left edits the nickname, Right the note: the prompt of the field each opens, and what the keys line says
    { sleep 1; k '\033[D'; sleep 0.5; k '\033'; sleep 0.5; k '\033'; sleep 1; } | tui
    contains "editor: Left opens the nickname field" "Nickname for " "$(cat "$T/tui.out")"
    lacks "editor: and not the note's" "Note for " "$(cat "$T/tui.out")"
    { sleep 1; k '\033[C'; sleep 0.5; k '\033'; sleep 0.5; k '\033'; sleep 1; } | tui
    contains "editor: Right opens the note field" "Note for " "$(cat "$T/tui.out")"
    lacks "editor: and not the nickname's" "Nickname for " "$(cat "$T/tui.out")"
    contains "editor: the keys line says Left is the nickname, Right the note" "Left nickname   Right note" \
        "$(sed "s/$(printf '\033')\[[0-9;?]*[a-zA-Z]//g" "$T/tui.out")"
    { sleep 1; k '\033'; sleep 0.5; } |
        timeout 30 script -qefc "stty rows 30 cols 80; NO_COLOR=1 $N" /dev/null >"$T/tui.out" 2>&1
    contains "editor: narrow, the same in arrows" "← nick  → note" "$(cat "$T/tui.out")"
    contains "help: Left edits the nickname, Right the note" "Left     edit the nickname    Right    edit the note" \
        "$("$N" help)"
    # Esc in a field, with no other key after it, leaves the field as it was
    { sleep 1; k '\033[D'; k '\025skipme'; k '\033'; sleep 0.5; k '\033'; sleep 1; } | tui
    "$N" resolve skipme >/dev/null 2>&1 && bad "editor: Esc leaves a field as it was" ||
        ok "editor: Esc leaves a field as it was"
    expect "editor: Esc keeps the field's nickname" "$A" "$("$N" resolve alice 2>&1)"
    { sleep 1; k '\033[D'; k '\025gone\r'; k '\033'; k 'y'; sleep 1; } | tui
    "$N" resolve gone >/dev/null 2>&1 && bad "editor: Esc, y loses the changes" || ok "editor: Esc, y loses the changes"
    { sleep 1; k '\033[D'; k '\025bad nick\r'; sleep 0.5; k '\033'; sleep 1; } | tui
    contains "editor: a bad nickname is explained" "a nickname is letters" "$(cat "$T/tui.out")"
    # a file changed by another gpgnick while the editor is open is not written over
    { sleep 1; k '\033[D'; k '\025racer\r'; "$N" set %alice --note raced 2>/dev/null; k '\r'; sleep 1.5
      k '\033'; k 'y'; sleep 1; } | tui
    contains "editor: a file changed meanwhile is not written over" "changed by another gpgnick" "$(cat "$T/tui.out")"
    contains "editor: the other change stays" "raced" "$("$N" list)"
    "$N" resolve racer >/dev/null 2>&1 && bad "editor: and its own is not saved" || ok "editor: and its own is not saved"
    # first save without a file: asks for the key, as gpgnick key does
    rm -f "$GPGNICK_FILE"
    { sleep 1; k '\033[D'; k 'fresh\r'; k '\r'; k '\r'; k '\033[B'; k '\r'; sleep 1.5; } | tui
    expect "editor: asks for a key the first time" "$A" "$("$N" key 2>&1)"
    expect "editor: and saves" "$A" "$("$N" resolve fresh 2>&1)"

    # --- install asks for the key of a file that has none, where the cursor is
    H2="env -u XDG_DATA_HOME -u XDG_BIN_HOME -u XDG_CONFIG_HOME HOME=$T/home2"
    inst() {
        rm -f "$T/k.gpg"
        timeout 60 script -qefc "stty rows 30 cols 120; ${1-} GPGNICK_FILE=$T/k.gpg $H2 $N install --no-rc" /dev/null \
            >"$T/inst.out" 2>&1
    }
    kfile() { GPGNICK_FILE=$T/k.gpg "$N" key 2>/dev/null; }
    { sleep 2; k '\r'; k '\033[B'; k '\r'; sleep 3; } | inst
    contains "install: asks for the file's key" "Which key should sign the nicknames file?" "$(cat "$T/inst.out")"
    contains "install: among the keys here" "Alice <alice@invalid>" "$(cat "$T/inst.out")"
    contains "install: or a new one, first and recommended" "A new key just for gpgnick (recommended)" \
        "$(cat "$T/inst.out")"
    contains "install: one not made for gpgnick is to be kept safe" "keep $A safe" "$(cat "$T/inst.out")"
    expect "install: Enter takes the one marked" "$A" "$(kfile)"
    { sleep 2; k '\033'; sleep 1.5; } | inst
    contains "install: Esc cancels" "no key chosen" "$(cat "$T/inst.out")"
    expect "install: and no key is set" "none yet" "$(kfile)"
    { sleep 2; k '\003'; sleep 1.5; } | inst; st=$?
    contains "install: Ctrl-C cancels too" "(cancelled)" "$(cat "$T/inst.out")"
    expect "install: and does not stop it" 0 "$st"
    mkdir -p "$T/g3" "$T/g4" && chmod 700 "$T/g3" "$T/g4"
    { sleep 2; k '\r'; k '\033'; sleep 1.5; } | inst "GNUPGHOME=$T/g3"
    contains "install: with no key that can do, says so" "no key here can both sign and encrypt" "$(cat "$T/inst.out")"
    contains "install: and asks whether to make one" "Make a key just for gpgnick? " "$(cat "$T/inst.out")"
    # a new key: gpg asks for its passphrase, and again to sign the file (here on the terminal, not through pinentry)
    echo 'pinentry-mode loopback' >"$T/g4/gpg.conf"
    { sleep 2; k '\r'; k '\r'; sleep 4; k 'pw\r'; sleep 6; k 'pw\r'; sleep 3; } | inst "GNUPGHOME=$T/g4"
    fp=$(GNUPGHOME=$T/g4 kfile)
    contains "install: makes a key just for gpgnick" "gpgnick nicknames (" \
        "$(GNUPGHOME=$T/g4 gpg -K --with-colons "$fp" 2>/dev/null | grep '^uid')"
    contains "install: that signs and encrypts and does not expire" "::scESC:" \
        "$(GNUPGHOME=$T/g4 gpg -K --with-colons "$fp" 2>/dev/null | awk -F: '$1=="sec"{print $7 "::" $12 ":"}')"
    lacks "list: the key made for gpgnick is not listed" "gpgnick nicknames (" \
        "$(GNUPGHOME=$T/g4 GPGNICK_FILE=$T/k.gpg "$N" list 2>&1)"
    lacks "list: nor its key ID" "$(printf %s "$fp" | tail -c 16)" "$(GNUPGHOME=$T/g4 GPGNICK_FILE=$T/k.gpg "$N" list 2>&1)"
    # gpgnick key on a terminal: the same choice; to plain text, asked once more (No is marked)
    GPGNICK_FILE=$T/r.gpg "$N" key "$A" >/dev/null 2>&1 </dev/null
    { sleep 2; k '\033[B'; k '\r'; sleep 0.5; k '\033[A'; k '\r'; k '\r'; sleep 3; } |
        timeout 60 script -qefc "stty rows 30 cols 120; GPGNICK_FILE=$T/r.gpg $N key" /dev/null >"$T/inst.out" 2>&1
    contains "key: on a terminal, the same choice" "Which key should sign the nicknames file?" "$(cat "$T/inst.out")"
    contains "key: the key in use marked" "(in use)" "$(cat "$T/inst.out")"
    contains "key: to plain text, asked once more" "Keep them in plain text? " "$(cat "$T/inst.out")"
    [ -f "$T/r.txt" ] && [ ! -e "$T/r.gpg" ] && ok "key: and kept so" || bad "key: and kept so"
    # a file whose signature cannot be checked: signed again only once its owner says so (No is marked)
    cp "$T/c.txt" "$T/c3.txt"
    { sleep 2; k '\r'; sleep 1; } |
        timeout 30 script -qefc "stty rows 30 cols 120; GPGNICK_FILE=$T/c3.gpg $N key" /dev/null >"$T/inst.out" 2>&1
    contains "key: a file that cannot be trusted, signed again when its owner says so" "Sign it as it is?" \
        "$(cat "$T/inst.out")"
    contains "key: and not otherwise" "cannot be checked" "$(GPGNICK_FILE=$T/c3.gpg "$N" resolve carols 2>&1)"
    { sleep 2; k '\033[A'; k '\r'; k '\r'; k '\033[B'; k '\r'; sleep 3; } |
        timeout 30 script -qefc "stty rows 30 cols 120; GPGNICK_FILE=$T/c3.gpg $N key" /dev/null >"$T/inst.out" 2>&1
    expect "key: signed again with a key that is here, it is used" "$A" \
        "$(GPGNICK_FILE=$T/c3.gpg "$N" resolve carols 2>&1)"
    # uninstall: the key made for gpgnick goes out of the keyring into ~, the nicknames stay, in plain text
    { sleep 2; k 'pw\r'; sleep 3; k 'pw\r'; sleep 3; } |
        timeout 60 script -qefc "GNUPGHOME=$T/g4 GPGNICK_FILE=$T/k.gpg $H2 $N uninstall --no-rc" /dev/null \
            >"$T/inst.out" 2>&1
    bak=$T/home2/gpgnick-key-$(echo "$fp" | cut -c25-).asc
    contains "uninstall: moves the key made for gpgnick out" "moved the key made for gpgnick" "$(cat "$T/inst.out")"
    contains "uninstall: into ~" "PRIVATE KEY BLOCK" "$(cat "$bak" 2>/dev/null)"
    GNUPGHOME=$T/g4 gpg -K "$fp" >/dev/null 2>&1 && bad "uninstall: and out of the keyring" ||
        ok "uninstall: and out of the keyring"
    [ -f "$T/k.txt" ] && [ ! -e "$T/k.gpg" ] && ok "uninstall: the nicknames left in plain text" ||
        bad "uninstall: the nicknames left in plain text"
    GNUPGHOME=$T/g4 gpg --import "$bak" >/dev/null 2>&1
    contains "uninstall: and gpg --import brings their signature back" "(plain text)" \
        "$(GNUPGHOME=$T/g4 GPGNICK_FILE=$T/k.gpg "$N" status)"
else
    echo "skip  editor tests (no util-linux script)"
fi

echo
if [ "$failures" -eq 0 ]; then echo "all passed"; else echo "$failures failed"; exit 1; fi
