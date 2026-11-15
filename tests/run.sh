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
# never a passphrase window on the desktop: what asks for one here asks on the terminal, or fails
unset DISPLAY WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS
cleanup() {
    GNUPGHOME=$T/g gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g2 gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g3 gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g4 gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g5 gpgconf --kill gpg-agent 2>/dev/null
    GNUPGHOME=$T/g6 gpgconf --kill gpg-agent 2>/dev/null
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
HEAD='  Type  Algorithm Key ID            Created     Expires     Usage  Status   Nickname       Note'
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
# each label starts in the column of what it is over, in the line of Alice's key (Status is blank there)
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
    w=$(LC_ALL=C.UTF-8 bash -c 'eval "$(sed -n "/^clip() {/,/^disp_width()/p" "$1")"
        for t in "a—b" "€5…" "主密钥" "한국" "😀x"; do disp_width "$t"; printf "%s " "$W"; done
        clip "主密钥abc" 5; printf "%s %s" "$CLIPPED" "$W"' _ "$N")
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
    lacks "list: nor its key ID" "${fp: -16}" "$(GNUPGHOME=$T/g4 GPGNICK_FILE=$T/k.gpg "$N" list 2>&1)"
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
