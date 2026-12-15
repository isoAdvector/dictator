#!/usr/bin/env bash
#
# dictator test suite
# -------------------
# Sources ../dictator and exercises every public entry point (dictator,
# getDictEntry, setDictEntry, deleteDictEntry, listDictEntries) plus the internal
# helpers (_dictHelp, _dictator_level, _dictator_expand, _dictator_optionsOf,
# _dictator_complete) against the fixtures in test/fixtures/. Each check prints
# "ok" or "FAIL <detail>"; a summary and non-zero exit follow any failure.
#
# The whole suite is re-run once per awk implementation found on the machine
# (the ambient awk, plus gawk / mawk / busybox awk / original-awk if present),
# because that is where portability bugs hide. Set DICTATOR_TEST_AWKS to a
# space-separated list of labels to restrict which are tried, e.g.
#
#     DICTATOR_TEST_AWKS="default gawk" ./test/run_tests.sh
#
# Env knobs:  QUIET=1  hide the per-check "ok" lines, show only FAIL/note.
#
# Usage:  ./test/run_tests.sh
#
# Exit:   0 = every check passed under every awk;  1 = something failed;
#         2 = harness could not start (dictator or fixtures missing).

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname -- "$SCRIPT_DIR")"
DICTATOR="$ROOT/dictator"
FIX="$SCRIPT_DIR/fixtures"

[ -f "$DICTATOR" ]            || { echo "run_tests: no dictator at $DICTATOR" >&2; exit 2; }
[ -f "$FIX/system/testDict" ] || { echo "run_tests: no fixtures at $FIX" >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/dictator-test.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# --------------------------------------------------------------------------
# assertion helpers  (pass / fail are counters in the enclosing scope)
# --------------------------------------------------------------------------
_ok()  { pass=$((pass + 1)); [ -n "${QUIET:-}" ] || printf '  ok    %s\n' "$1"; }
_bad() { fail=$((fail + 1)); printf '  FAIL  %s\n' "$1"; shift
         for _l in "$@"; do printf '          %s\n' "$_l"; done; }
note() { printf '  note  %s\n' "$1"; }
section() { [ -n "${QUIET:-}" ] || printf '\n-- %s\n' "$1"; }

eq()           { [ "$2" = "$3" ] && _ok "$1" || _bad "$1" "expected: [$2]" "actual:   [$3]"; }
contains()     { case "$2" in *"$3"*) _ok "$1";; *) _bad "$1" "want substring: [$3]" "in: [$2]";; esac; }
not_contains() { case "$2" in *"$3"*) _bad "$1" "unexpected substring: [$3]" "in: [$2]";; *) _ok "$1";; esac; }
rc_is()        { [ "$2" = "$3" ] && _ok "$1" || _bad "$1" "expected rc $2, got $3"; }

line_present() { printf '%s\n' "$2" | grep -qxF -- "$3" && _ok "$1" || _bad "$1" "missing exact line: [$3]"; }
line_absent()  { printf '%s\n' "$2" | grep -qxF -- "$3" && _bad "$1" "unexpected exact line: [$3]" || _ok "$1"; }
line_count()   { c=$(printf '%s\n' "$3" | grep -cxF -- "$4"); [ "$c" = "$2" ] && _ok "$1" || _bad "$1" "expected $2 lines [$4], got $c"; }

in_reply()     { for _x in "${COMPREPLY[@]}"; do [ "$_x" = "$2" ] && { _ok "$1"; return; }; done
                 _bad "$1" "COMPREPLY lacks [$2]" "got: ${COMPREPLY[*]}"; }
reply_suffix() { for _x in "${COMPREPLY[@]}"; do case "$_x" in *"$2") { _ok "$1"; return; };; esac; done
                 _bad "$1" "no COMPREPLY entry ends with [$2]" "got: ${COMPREPLY[*]}"; }
reply_min()    { [ "${#COMPREPLY[@]}" -ge "$2" ] && _ok "$1" || _bad "$1" "expected >= $2 replies, got ${#COMPREPLY[@]}"; }

# run a command, capturing stdout in OUT, stderr in ERR, status in RC
run() { OUT="$("$@" 2>"$WORK/err")"; RC=$?; ERR="$(cat "$WORK/err")"; }

# a clean copy of the fixtures; echoes the case directory
fresh() {
    rm -rf "$WORK/case"; mkdir -p "$WORK/case/system"
    cp "$FIX/system/testDict" "$FIX/system/controlDict" "$FIX/system/fvSolution" \
       "$WORK/case/system/" || exit 2
    printf '%s' "$WORK/case"
}

# drive the completion function; fills COMPREPLY
complete_at() {
    COMP_LINE="$1"; COMP_POINT="${#1}"; COMPREPLY=()
    _dictator_complete
}

# ========================================================================
# the suite proper
# ========================================================================
run_suite() {
    local C f list lvl d before bare id
    C="$(fresh)"; f="$C/system/testDict"

    section "sourcing"
    eq   "dictator() defined"        function "$(type -t dictator)"
    eq   "getDictEntry() defined"    function "$(type -t getDictEntry)"
    eq   "setDictEntry() defined"    function "$(type -t setDictEntry)"
    eq   "listDictEntries() defined" function "$(type -t listDictEntries)"
    eq   "_DICTATOR_DIR points at repo" "$ROOT" "$_DICTATOR_DIR"

    section "getDictEntry - plain values"
    run getDictEntry "$f" scalarEntry ; rc_is "scalarEntry rc" 0 "$RC"; eq "scalarEntry" 3.14159 "$OUT"
    run getDictEntry "$f" wordEntry   ; eq "wordEntry"   kOmegaSST "$OUT"
    run getDictEntry "$f" switchEntry ; eq "switchEntry" yes       "$OUT"
    run getDictEntry "$f" commentedValue ; eq "trailing // comment stripped from value" 42 "$OUT"

    section "getDictEntry - list values"
    run getDictEntry "$f" emptyList ; eq "emptyList" "( )" "$OUT"
    run getDictEntry "$f" intList   ; eq "intList"   "( 1 2 3 4 )" "$OUT"
    run getDictEntry "$f" multiLineList
    case "$OUT" in "("*) _ok "multiLineList starts with (";; *) _bad "multiLineList starts with (" "[$OUT]";; esac
    contains "multiLineList keeps interior" "$OUT" "0.2"
    run getDictEntry "$f" subDict.interp ; eq "nested parens in value" "table ( (0 1) (1 2) )" "$OUT"

    section "getDictEntry - layout quirks"
    run getDictEntry "$f" packedA ; eq "packed line, 1st" 1 "$OUT"
    run getDictEntry "$f" packedB ; eq "packed line, 2nd" 2 "$OUT"
    run getDictEntry "$f" packedC ; eq "packed line, 3rd" 3 "$OUT"
    run getDictEntry "$f" splitEntry ; eq "value on next line" splitValue "$OUT"
    run getDictEntry "$f" noValueEntry ; rc_is "empty-value entry rc" 0 "$RC"; eq "empty-value entry" "" "$OUT"

    section "getDictEntry - nested paths"
    run getDictEntry "$f" subDict.alpha             ; eq "subDict.alpha" 0.5 "$OUT"
    run getDictEntry "$f" subDict.beta              ; eq "subDict.beta"  1.5 "$OUT"
    run getDictEntry "$f" subDict.nested.gamma      ; eq "two levels deep"   2.5 "$OUT"
    run getDictEntry "$f" subDict.nested.deep.delta ; eq "three levels deep" 3.5 "$OUT"
    run getDictEntry "$f" onlySubDicts.inner.x      ; eq "inside only-subdict dict" 10 "$OUT"

    section "getDictEntry - quoted keys"
    run getDictEntry "$f" 'solvers."(U|k|epsilon)".solver'         ; eq "regex key, solver"         PBiCGStab "$OUT"
    run getDictEntry "$f" 'solvers."(U|k|epsilon)".preconditioner' ; eq "regex key, preconditioner" DILU "$OUT"
    run getDictEntry "$f" 'solvers."(U|k|epsilon)".tolerance'      ; eq "regex key, tolerance"      1e-08 "$OUT"
    run getDictEntry "$f" 'solvers."alpha.water.*".nAlphaCorr'     ; eq "dot inside quotes, 1"      2 "$OUT"
    run getDictEntry "$f" 'solvers."alpha.water.*".cAlpha'         ; eq "dot inside quotes, 2"      1 "$OUT"
    run getDictEntry "$f" solvers.p.solver                         ; eq "plain key beside quoted ones" PCG "$OUT"
    run getDictEntry "$f" solvers.p.relTol                         ; eq "solvers.p.relTol"          0.05 "$OUT"
    run getDictEntry "$f" divSchemes.default                       ; eq "divSchemes.default"        none "$OUT"
    run getDictEntry "$f" 'divSchemes."div\(phi,alpha\)"'          ; eq "escaped parens in key"     "Gauss vanLeer" "$OUT"

    section "getDictEntry - the FoamFile header"
    run getDictEntry "$f" FoamFile.object  ; eq "FoamFile.object readable by name" testDict "$OUT"
    run getDictEntry "$f" FoamFile.version ; eq "FoamFile.version readable by name" 2.0 "$OUT"

    section "getDictEntry - error paths"
    run getDictEntry "$f" noSuchKey ; rc_is "missing key rc" 1 "$RC"; contains "missing key message" "$ERR" "not found"
    contains "missing key names the file" "$ERR" "in file:"
    run getDictEntry "$f" dupKey ; rc_is "ambiguous key rc" 1 "$RC"; contains "ambiguous key message" "$ERR" "matched 2"
    run getDictEntry "$WORK/does/not/exist" anything ; rc_is "missing file rc" 1 "$RC"; contains "missing file message" "$ERR" "not found"
    run getDictEntry onlyOneArg ; rc_is "wrong arg count rc" 1 "$RC"; contains "usage on wrong arg count" "$ERR" "Usage: getDictEntry"

    section "listDictEntries"
    list="$(listDictEntries "$f")"
    line_present "lists a plain entry"        "$list" "scalarEntry"
    line_present "lists a deeply nested entry" "$list" "subDict.nested.deep.delta"
    line_present "lists an entry beside quoted keys" "$list" "solvers.p.solver"
    line_present "lists a quoted key with a dot" "$list" 'solvers."alpha.water.*".cAlpha'
    line_present "lists an entry in an only-subdict dict" "$list" "onlySubDicts.inner.x"
    line_present "lists a quoted key with escaped parens" "$list" 'divSchemes."div\(phi,alpha\)"'
    line_absent  "does not list a bare sub-dict name" "$list" "subDict"
    line_absent  "does not list a bare quoted-dict parent" "$list" "solvers"
    line_absent  "does not list an empty dict" "$list" "emptyDict"
    line_absent  "hides FoamFile.object"  "$list" "FoamFile.object"
    line_absent  "hides FoamFile.version" "$list" "FoamFile.version"
    line_count   "duplicate key appears twice in a listing" 2 "$list" "dupKey"

    section "_dictator_level - one level at a time"
    lvl="$(_dictator_level "$f" "")"
    line_present "top level: plain entry"      "$lvl" "scalarEntry"
    line_present "top level: sub-dict keeps ." "$lvl" "subDict."
    line_present "top level: quoted-dict parent keeps ." "$lvl" "solvers."
    line_present "top level: divSchemes keeps ." "$lvl" "divSchemes."
    line_count   "top level: duplicate key collapses to one" 1 "$lvl" "dupKey"
    line_absent  "top level: does not leak a child" "$lvl" "subDict.alpha"
    line_absent  "top level: empty dict absent"     "$lvl" "emptyDict."
    lvl="$(_dictator_level "$f" "subDict.")"
    line_present "subDict/: direct child"     "$lvl" "subDict.alpha"
    line_present "subDict/: interp child"     "$lvl" "subDict.interp"
    line_present "subDict/: nested sub-dict keeps ." "$lvl" "subDict.nested."
    line_absent  "subDict/: does not leak a grandchild" "$lvl" "subDict.nested.gamma"
    lvl="$(_dictator_level "$f" "solvers.")"
    line_present "solvers/: regex sub-dict"        "$lvl" 'solvers."(U|k|epsilon)".'
    line_present "solvers/: dotted-name sub-dict"  "$lvl" 'solvers."alpha.water.*".'
    line_present "solvers/: plain sub-dict"        "$lvl" "solvers.p."
    lvl="$(_dictator_level "$f" 'solvers."alpha.water.*".')"
    line_present "quoted dict step-in: child 1" "$lvl" 'solvers."alpha.water.*".nAlphaCorr'
    line_present "quoted dict step-in: child 2" "$lvl" 'solvers."alpha.water.*".cAlpha'
    eq           "quoted dict step-in: exactly two children" 2 "$(printf '%s\n' "$lvl" | grep -c .)"

    section "setDictEntry - replace in place"
    C="$(fresh)"; f="$C/system/testDict"; cp "$f" "$WORK/orig"
    run setDictEntry "$f" scalarEntry 2.71828 ; rc_is "replace rc 0" 0 "$RC"
    run getDictEntry "$f" scalarEntry ; eq "replaced value round-trips" 2.71828 "$OUT"
    d="$(diff "$WORK/orig" "$f" | grep -c '^[<>] ')"
    eq "replace touched exactly one line pair" 2 "$d"
    contains "a nearby comment survived" "$(cat "$f")" "the answer"
    run getDictEntry "$f" wordEntry ; eq "an unrelated entry is untouched" kOmegaSST "$OUT"
    run setDictEntry "$f" switchEntry yes ; rc_is "no-op replace still rc 0" 0 "$RC"
    run getDictEntry "$f" 'solvers."alpha.water.*".cAlpha' ; c0="$OUT"
    run setDictEntry "$f" 'solvers."alpha.water.*".cAlpha' 3 ; rc_is "replace a quoted-key value rc" 0 "$RC"
    run getDictEntry "$f" 'solvers."alpha.water.*".cAlpha' ; eq "quoted-key value replaced" 3 "$OUT"

    section "setDictEntry - clearing a value"
    C="$(fresh)"; f="$C/system/testDict"
    run setDictEntry "$f" wordEntry "" ; rc_is "clear rc 0" 0 "$RC"
    run getDictEntry "$f" wordEntry ; rc_is "cleared entry still readable" 0 "$RC"; eq "cleared value is empty" "" "$OUT"
    run setDictEntry "$f" wordEntry restored ; rc_is "re-set rc 0" 0 "$RC"
    run getDictEntry "$f" wordEntry ; eq "value restored after clear" restored "$OUT"

    section "setDictEntry -add - create missing entries"
    C="$(fresh)"; f="$C/system/testDict"
    run setDictEntry -add "$f" subDict.newKey 99 ; rc_is "add into a normal sub-dict rc 2" 2 "$RC"
    run getDictEntry "$f" subDict.newKey ; eq "added entry round-trips" 99 "$OUT"
    grep -qE '^    newKey' "$f" && _ok "added entry indented to match siblings" || _bad "added entry indented to match siblings" "$(grep -n newKey "$f")"
    run getDictEntry "$f" subDict.alpha ; eq "siblings still fine after add" 0.5 "$OUT"
    run setDictEntry -add "$f" onlySubDicts.newTop 7 ; rc_is "add into an only-subdict dict rc 2" 2 "$RC"
    run getDictEntry "$f" onlySubDicts.newTop ; eq "added into only-subdict dict round-trips" 7 "$OUT"
    run setDictEntry "$f" alsoMissing 5 ; rc_is "plain set of a missing key rc 1" 1 "$RC"
    contains "plain set of a missing key is refused" "$ERR" "not found"
    run setDictEntry -add "$f" subDict.alpha 0.75 ; rc_is "-add of an existing entry replaces it rc 0" 0 "$RC"
    run getDictEntry "$f" subDict.alpha ; eq "-add of an existing entry set its value" 0.75 "$OUT"

    section "setDictEntry -add - create missing sub-dicts"
    C="$(fresh)"; f="$C/system/testDict"; cp "$f" "$WORK/orig"
    run setDictEntry "$f" ghostDict.child 1 ; rc_is "plain set below a missing dict rc 1" 1 "$RC"
    eq "plain set below a missing dict left the file alone" "" "$(diff "$WORK/orig" "$f")"
    run setDictEntry -add "$f" ghostDict.child 1 ; rc_is "add below a missing top-level dict rc 2" 2 "$RC"
    run getDictEntry "$f" ghostDict.child ; eq "entry in a created top-level dict round-trips" 1 "$OUT"
    line_present "created dict name at top level" "$(cat "$f")" "ghostDict"
    line_present "created dict entry indented one level" "$(cat "$f")" "    child           1;"
    run setDictEntry -add "$f" ghostDict.other 2 ; rc_is "second key into the created dict rc 2" 2 "$RC"
    run getDictEntry "$f" ghostDict.other ; eq "second key round-trips" 2 "$OUT"
    run getDictEntry "$f" ghostDict.child ; eq "first key kept beside the second" 1 "$OUT"
    line_count "the created dict exists once" 1 "$(cat "$f")" "ghostDict"
    run setDictEntry -add "$f" subDict.newDict.deeper.leaf 5 ; rc_is "add two dicts deep inside a sub-dict rc 2" 2 "$RC"
    run getDictEntry "$f" subDict.newDict.deeper.leaf ; eq "entry two created dicts deep round-trips" 5 "$OUT"
    line_present "deepest created entry indented three levels" "$(cat "$f")" "            leaf            5;"
    run getDictEntry "$f" subDict.nested.deep.delta ; eq "existing deep entry intact" 3.5 "$OUT"
    run getDictEntry "$f" subDict.beta ; eq "sibling of the created dict intact" 1.5 "$OUT"
    run setDictEntry -add "$f" emptyDict.k 4 ; rc_is "add into an existing empty dict rc 2" 2 "$RC"
    run getDictEntry "$f" emptyDict.k ; eq "entry in a formerly empty dict round-trips" 4 "$OUT"
    run setDictEntry -add "$f" 'solvers."U.*".tolerance' 1e-6 ; rc_is "add into a created quoted dict rc 2" 2 "$RC"
    run getDictEntry "$f" 'solvers."U.*".tolerance' ; eq "entry in a created quoted dict round-trips" 1e-6 "$OUT"
    run getDictEntry "$f" solvers.p.solver ; eq "existing solver intact after quoted add" PCG "$OUT"
    cp "$f" "$WORK/before"
    run setDictEntry -add "$f" scalarEntry.child 1 ; rc_is "add below a plain entry rc 1" 1 "$RC"
    contains "add below a plain entry explains why" "$ERR" "not a dictionary"
    eq "add below a plain entry left the file alone" "" "$(diff "$WORK/before" "$f")"
    list="$(listDictEntries "$f")"
    line_present "created entries are listed" "$list" "subDict.newDict.deeper.leaf"
    line_present "created quoted entry is listed" "$list" 'solvers."U.*".tolerance'

    section "setDictEntry - preserves a missing final newline"
    printf 'x 1;\ny 2;' > "$WORK/nonl"
    run setDictEntry "$WORK/nonl" x 3 ; rc_is "set on newline-less file rc 0" 0 "$RC"
    run getDictEntry "$WORK/nonl" y ; eq "other entry intact after rewrite" 2 "$OUT"
    eq "file now ends with a newline" "" "$(tail -c1 "$WORK/nonl")"

    section "setDictEntry - read-only target"
    if [ "$(id -u)" = 0 ]; then
        note "skipped: running as root, file mode is not enforced"
    else
        C="$(fresh)"; f="$C/system/testDict"; chmod 0444 "$f"
        run setDictEntry "$f" scalarEntry 9 ; rc_is "read-only file rc 1" 1 "$RC"
        contains "read-only file is reported" "$ERR" "could not write"
        run getDictEntry "$f" scalarEntry ; eq "read-only file was not changed" 3.14159 "$OUT"
        chmod 0644 "$f"
    fi

    section "deleteDictEntry - removing one entry"
    C="$(fresh)"; f="$C/system/testDict"
    before=$(wc -l < "$f")
    run deleteDictEntry "$f" scalarEntry ; rc_is "delete rc 0" 0 "$RC"
    run getDictEntry "$f" scalarEntry ; rc_is "the entry is gone" 1 "$RC"
    run listDictEntries "$f" ; line_absent "gone from the listing" "$OUT" "scalarEntry"
    eq "the entry took its whole line" "$((before - 1))" "$(wc -l < "$f")"
    run getDictEntry "$f" wordEntry ; eq "the line below is untouched" kOmegaSST "$OUT"

    # a comment trailing the entry explains the entry, so it goes with it
    run deleteDictEntry "$f" commentedValue ; rc_is "delete with trailing comment rc" 0 "$RC"
    not_contains "the trailing comment went too" "$(cat "$f")" "the answer"
    contains "a comment above it stayed" "$(cat "$f")" "a value carrying a trailing line comment"

    # one of several entries packed onto a line takes only itself
    run deleteDictEntry "$f" packedB ; rc_is "delete from a packed line rc" 0 "$RC"
    contains "the packed line keeps its neighbours" "$(cat "$f")" "packedA 1; packedC 3;"
    run getDictEntry "$f" packedC ; eq "the packed neighbour still reads" 3 "$OUT"

    # entries whose text spans lines, or that have no value at all
    run deleteDictEntry "$f" multiLineList ; rc_is "delete a multi-line value rc" 0 "$RC"
    not_contains "the whole multi-line value went" "$(cat "$f")" "0.2"
    run deleteDictEntry "$f" noValueEntry ; rc_is "delete an entry with no value rc" 0 "$RC"
    run listDictEntries "$f" ; line_absent "the empty entry is gone" "$OUT" "noValueEntry"
    run deleteDictEntry "$f" 'solvers."alpha.water.*".cAlpha' ; rc_is "delete under a quoted key rc" 0 "$RC"
    run listDictEntries "$f" ; line_absent "the quoted-key entry is gone" "$OUT" 'solvers."alpha.water.*".cAlpha'
    line_present "its sibling stayed" "$OUT" 'solvers."alpha.water.*".nAlphaCorr'

    section "directives inside a value  (#eval, #calc, #codeStream, #{ #})"
    C="$(fresh)"; f="$C/system/directives"
    cat > "$f" <<'EOD'
#include "params"
endTime         #eval{ 10*$T };
deltaT          0.01;
quoted          #calc "2*$b; }";
afterQuoted     1;
inList          (#eval{1+1} 0 0);
afterList       2;
split
#eval
{
    2*(3+1)
};
afterSplit      3;
code
#{
    if (x) { y = "a; } // it
#};
afterCode       4;
stream #codeStream
{
    code #{ os << "}"; { #};
    codeOptions #{ -I. #}; // a stray }
};
afterStream     5;
packedE #eval{ 1 }; packedF 6;
sub
{
    #includeEtc "x"
    v           #eval{ 1 };
    w           7;
}
last            8;
EOD
    cp "$f" "$C/directives.orig"
    run listDictEntries "$f"
    eq "every entry is listed, and nothing else" \
       "endTime deltaT quoted afterQuoted inList afterList split afterSplit code afterCode stream afterStream packedE packedF sub.v sub.w last" \
       "$(printf '%s\n' "$OUT" | tr '\n' ' ' | sed 's/ $//')"
    run getDictEntry "$f" endTime ; eq "get an #eval value" '#eval{ 10*$T }' "$OUT"
    run getDictEntry "$f" inList ;  eq "get a list holding #eval" '(#eval{1+1} 0 0)' "$OUT"
    run getDictEntry "$f" quoted ;  eq "get a #calc value" '#calc "2*$b; }"' "$OUT"
    # replacing or deleting any of them must leave every other line as it was
    run setDictEntry "$f" endTime 5 ; rc_is "replace an #eval value rc" 0 "$RC"
    eq "only that value changed" "$(sed 's/#eval{ 10\*$T }/5/' "$C/directives.orig")" "$(cat "$f")"
    for d in endTime:deltaT quoted:afterQuoted inList:afterList split:afterSplit \
             code:afterCode stream:afterStream packedE:packedF sub.v:sub.w; do
        cp "$C/directives.orig" "$f"
        before=$(getDictEntry "$f" "${d#*:}")
        run setDictEntry "$f" "${d%:*}" 99
        run getDictEntry "$f" "${d%:*}" ; eq "replace ${d%:*}" 99 "$OUT"
        run getDictEntry "$f" "${d#*:}" ; eq "  ${d#*:} survives it" "$before" "$OUT"
        cp "$C/directives.orig" "$f"
        run deleteDictEntry "$f" "${d%:*}" ; rc_is "delete ${d%:*}" 0 "$RC"
        run getDictEntry "$f" "${d#*:}" ; eq "  ${d#*:} survives it" "$before" "$OUT"
    done
    # an added entry goes after the directive, not into the middle of it
    cp "$C/directives.orig" "$f"
    run setDictEntry "$f" endTime '#eval{ 2*$T }' ; run getDictEntry "$f" endTime
    eq "a directive can be written as a value" '#eval{ 2*$T }' "$OUT"
    printf 'a #eval{ 1 };\n' > "$f"
    run setDictEntry -add "$f" b 2 ; rc_is "add after an #eval entry rc" 2 "$RC"
    eq "the added entry follows it" "a #eval{ 1 };|b 2;|" "$(tr '\n' '|' < "$f")"

    section "braced variables  (\${T}, \${{ expr }})"
    f="$C/system/braced"
    cat > "$f" <<'EOD'
endTime         ${T};
deltaT          0.01;
joined          "a"${T}/b${U};
expr            ${{ 2*${T} }};
inList          (${T} 0 0);
sub
{
    ${common};
    v           ${T:-5};
    w           7;
}
plane
{
    ${_plane}
    bounds      (0 1);
    $common     // a comment
    "quoted.*"  1;
    $common
    #include    "x"
    z           2;
    $common
}
$dictName
{
    a           1;
}
wall${T} { type wall; }
last            8;
EOD
    cp "$f" "$C/braced.orig"
    run listDictEntries "$f"
    eq "every entry is listed, and nothing else" \
       'endTime deltaT joined expr inList sub.${common} sub.v sub.w plane.bounds plane."quoted.*" plane.z $dictName.a wall${T}.type last' \
       "$(printf '%s\n' "$OUT" | tr '\n' ' ' | sed 's/ $//')"
    run getDictEntry "$f" endTime ; eq "get a \${T} value" '${T}' "$OUT"
    run getDictEntry "$f" joined ;  eq "get a value with \${T} inside" '"a"${T}/b${U}' "$OUT"
    run getDictEntry "$f" expr ;    eq "get a \${{ }} value" '${{ 2*${T} }}' "$OUT"
    run setDictEntry -add "$f" endTime 5 ; rc_is "-add replaces it, not duplicates it" 0 "$RC"
    eq "only that value changed" "$(sed '1s/\${T}/5/' "$C/braced.orig")" "$(cat "$f")"
    cp "$C/braced.orig" "$f"
    run deleteDictEntry "$f" endTime ; rc_is "delete a \${T} entry rc" 0 "$RC"
    eq "only that line went" "$(sed 1d "$C/braced.orig")" "$(cat "$f")"

    section "deleteDictEntry - what it refuses"
    C="$(fresh)"; f="$C/system/testDict"
    run deleteDictEntry "$f" subDict ; rc_is "a sub-dictionary is refused" 1 "$RC"
    contains "and says why" "$ERR" "is a sub-dictionary, not an entry"
    run getDictEntry "$f" subDict.alpha ; eq "the sub-dictionary is untouched" 0.5 "$OUT"
    run deleteDictEntry "$f" dupKey ; rc_is "an ambiguous path is refused" 1 "$RC"
    contains "ambiguity is reported" "$ERR" "matched 2 times"
    run deleteDictEntry "$f" noSuchKey ; rc_is "a missing path is refused" 1 "$RC"
    contains "a missing path is reported" "$ERR" "not found"
    run deleteDictEntry "$f" ; rc_is "wrong argument count is refused" 1 "$RC"
    contains "wrong argument count prints usage" "$ERR" "Usage: deleteDictEntry"

    if [ "$(id -u)" = 0 ]; then
        note "skipped: running as root, file mode is not enforced"
    else
        chmod 0444 "$f"
        run deleteDictEntry "$f" wordEntry ; rc_is "read-only file rc 1" 1 "$RC"
        contains "read-only file is reported" "$ERR" "could not write"
        chmod 0644 "$f"
        run getDictEntry "$f" wordEntry ; eq "read-only file was not changed" kOmegaSST "$OUT"
        eq "no temporary file is left behind" "" "$(ls "$C/system" | grep deleteDictEntry)"
    fi

    section "dictator <file> <key> -delete  (and how to undo it)"
    C="$(fresh)"; f="$C/system/testDict"
    run dictator "$f" wordEntry -delete ; rc_is "-delete rc" 0 "$RC"
    contains "says what it removed"   "$OUT" "Deleted wordEntry = kOmegaSST"
    contains "prints the way back"    "$OUT" "restore with: dictator $f wordEntry kOmegaSST"
    run getDictEntry "$f" wordEntry ; rc_is "the entry is gone" 1 "$RC"
    # a value needing quotes is printed quoted, so the line can be pasted back
    run dictator "$f" subDict.interp -delete
    contains "a value holding spaces is quoted" "$OUT" "restore with: dictator $f subDict.interp 'table ( (0 1) (1 2) )'"
    # and the line really does put it back
    run dictator "$f" subDict.interp 'table ( (0 1) (1 2) )'
    run getDictEntry "$f" subDict.interp ; eq "the restore line round-trips" "table ( (0 1) (1 2) )" "$OUT"
    # TAB hands over a sub-dict with its trailing ".", so the refusal has to see through it
    run dictator "$f" subDict. -delete ; rc_is "trailing dot on a sub-dict rc" 1 "$RC"
    contains "trailing dot still names the dictionary" "$ERR" "\"subDict\" is a sub-dictionary"
    run dictator "$f" noSuchKey -delete ; rc_is "-delete on a missing key rc" 1 "$RC"
    contains "-delete on a missing key says so" "$ERR" "not found"
    # -rm is the same thing spelled shorter
    run dictator "$f" switchEntry -rm ; rc_is "-rm rc" 0 "$RC"
    contains "-rm says what it removed" "$OUT" "Deleted switchEntry = yes"
    contains "-rm prints the way back"  "$OUT" "restore with: dictator $f switchEntry yes"
    run getDictEntry "$f" switchEntry ; rc_is "-rm removed the entry" 1 "$RC"
    run dictator "$f" subDict -rm ; rc_is "-rm refuses a sub-dictionary" 1 "$RC"
    contains "-rm says why" "$ERR" "is a sub-dictionary, not an entry"

    section "dictator - the wrapper"
    C="$(fresh)"; f="$C/system/testDict"
    run dictator "$f" scalarEntry ; rc_is "2 args -> get rc" 0 "$RC"; eq "2 args -> get value" 3.14159 "$OUT"
    run dictator "$f" scalarEntry 9.9 ; rc_is "3 args on existing -> set rc" 0 "$RC"; contains "3 args on existing says Set" "$OUT" "Set"
    run getDictEntry "$f" scalarEntry ; eq "wrapper set took effect" 9.9 "$OUT"
    run dictator "$f" brandNewKey ripe ; rc_is "3 args on missing -> add rc" 0 "$RC"; contains "3 args on missing says Added" "$OUT" "Added"
    run getDictEntry "$f" brandNewKey ; eq "wrapper add took effect" ripe "$OUT"
    # a script started from a shell that sourced dictator inherits it
    out=$(cd "$C" && bash --norc --noprofile -c 'type -t dictator; dictator system/testDict inheritedKey 1' 2>&1)
    contains "a child script inherits dictator" "$out" "function"
    contains "the inherited dictator adds" "$out" "Added inheritedKey = 1"
    out=$(cd "$C" && bash --norc --noprofile -c 'dictator system/testDict scalarEntry' 2>&1)
    eq "the inherited dictator reads" 9.9 "$out"
    # under set -e a script goes on after a set, an add, a read and a delete,
    # and stops on a real failure
    out=$(cd "$C" && bash --norc --noprofile -c 'set -e; dictator system/testDict scalarEntry 1.5 > /dev/null
        dictator system/testDict setEKey 1 > /dev/null; v=$(dictator system/testDict setEKey)
        dictator system/testDict setEKey -delete > /dev/null; echo "reached $v"' 2>&1)
    eq "set -e: set, add, read and delete go on" "reached 1" "$out"
    out=$(cd "$C" && bash --norc --noprofile -c 'set -e; dictator system/noSuchFile key 1; echo reached' 2>&1)
    not_contains "set -e: a missing file stops the script" "$out" "reached"
    run dictator ; rc_is "no args rc" 1 "$RC"; contains "no args prints usage" "$ERR" "Usage: dictator"
    run dictator "$f" a b c ; rc_is "too many args rc" 1 "$RC"; contains "too many args prints usage" "$ERR" "Usage: dictator"
    run dictator -help ; rc_is "-help rc" 0 "$RC"
    contains "-help shows usage"       "$OUT" "Usage: dictator <dictFile> <parameter>"
    contains "-help shows DB provenance" "$OUT" "Parameter help generated from OpenFOAM"

    section "dictator <file> <key> -help  (the parameter database)"
    C="$(fresh)"; f="$C/system/controlDict"
    run dictator "$f" adjustTimeStep -help ; rc_is "known key rc" 0 "$RC"
    contains "known key: header line"  "$OUT" "adjustTimeStep  =  yes"
    contains "known key: attributes"   "$OUT" "Switch"
    contains "known key: scope + source tag" "$OUT" "[controlDict, curated,"
    contains "known key: description"  "$OUT" "Whether the time step is adjusted"
    run dictator "$f" startFrom -help ; rc_is "key with options rc" 0 "$RC"
    contains "options are rendered" "$OUT" "options: firstTime"
    run dictator "$f" totallyMadeUpKey -help ; rc_is "unknown key rc" 0 "$RC"
    contains "unknown key: says so" "$OUT" "No information"

    section "dictator <file> <subDict> -help  (standard-key table)"
    C="$(fresh)"; f="$C/system/fvSolution"
    run dictator "$f" PIMPLE -help ; rc_is "PIMPLE -help rc" 0 "$RC"
    contains "keeps the single-entry header"  "$OUT" "dictionary, optional   [fvSolution, curated,"
    contains "PIMPLE description"             "$OUT" "Controls for the PIMPLE pressure-velocity loop"
    contains "opens the key table"            "$OUT" "standard keys:"
    contains "documented key, value from file" "$OUT" "nOuterCorrectors  =  3"
    contains "value read even when non-default" "$OUT" "momentumPredictor  =  no"
    contains "undocumented-in-file key marked" "$OUT" "turbOnFinalIterOnly   (not set)"
    contains "each key carries its meaning"    "$OUT" "Pressure-correction (PISO) solves per outer iteration."
    contains "each key carries type + default" "$OUT" "label, optional, default 1"
    contains "flags keys not in the database"  "$OUT" "also set here, not in the database: turbulentPotato"
    not_contains "residualControl is documented, not flagged as extra" "$OUT" "database: turbulentPotato, residualControl"
    run dictator "$f" PIMPLE.nCorrectors -help ; rc_is "nested key still single-entry rc" 0 "$RC"
    contains "nested key resolves to its own record" "$OUT" "PIMPLE.nCorrectors  =  2"
    not_contains "nested key does not open a table" "$OUT" "standard keys:"
    run dictator "$f" nCorrectors -help ; rc_is "bare leaf still works rc" 0 "$RC"
    not_contains "bare leaf is not treated as a sub-dict" "$OUT" "standard keys:"
    run dictator "$f" SIMPLE -help ; rc_is "SIMPLE -help rc" 0 "$RC"
    contains "SIMPLE table lists its keys" "$OUT" "consistent   (not set)"

    # TAB hands over a sub-dict with its trailing ".", so -help has to accept it
    run dictator "$f" PIMPLE -help ; bare="$OUT"
    run dictator "$f" PIMPLE. -help ; rc_is "trailing dot -help rc" 0 "$RC"
    eq "trailing dot reads as the dictionary itself" "$bare" "$OUT"
    run dictator "$f" PIMPLE.residualControl -help ; bare="$OUT"
    run dictator "$f" PIMPLE.residualControl. -help ; rc_is "nested trailing dot rc" 0 "$RC"
    eq "trailing dot works at depth" "$bare" "$OUT"

    section "dictator <file> -help  (whole-dictionary description)"
    C="$(fresh)"
    run dictator "$C/system/controlDict" -help ; rc_is "file -help rc" 0 "$RC"
    contains "names the dictionary"      "$OUT" "controlDict"
    contains "describes its purpose"     "$OUT" "Run control for a case"
    contains "shows an example"          "$OUT" "example:"
    contains "example is real content"   "$OUT" "writeControl"
    run dictator "$C/system/fvSolution" -help ; rc_is "fvSolution file -help rc" 0 "$RC"
    contains "fvSolution purpose"        "$OUT" "How the equations are solved"
    contains "fvSolution example"        "$OUT" "PIMPLE"
    run dictator "$C/system/testDict" -help ; rc_is "undocumented file -help rc" 0 "$RC"
    contains "undocumented dictionary says so" "$OUT" "No file-level description for testDict"
    complete_at "dictator $C/system/controlDict -he"
    in_reply "-he completes to -help at arg 2" "-help"

    section "dictator -version"
    run dictator -version ; rc_is "-version rc" 0 "$RC"
    contains "names the commit or says there is none" "$OUT" \
             "$(git -C "$ROOT" log -1 --format=%h 2>/dev/null || echo 'no git checkout')"
    contains "reports where it is loaded from" "$OUT" "$ROOT"
    id=$(_dictator_filesId)
    contains "-version carries the files id" "$OUT" "$id"
    contains "-help carries it too" "$(DICTATOR_PAGER=cat dictator -help)" "$id"

    # the id has to cover the data files: the help text comes out of them, so a
    # stale database must not hide behind an up-to-date script
    cp "$ROOT/dictator" "$ROOT/dictatorHelp" "$ROOT/dictatorHelp.files" "$WORK/"
    ( _DICTATOR_DIR="$WORK"
      [ "$(_dictator_filesId)" = "$id" ] || exit 1
      echo "# edit" >> "$WORK/dictatorHelp"
      [ "$(_dictator_filesId)" != "$id" ] || exit 2 )
    case $? in
        0) _ok "an edited data file moves the id" ;;
        1) _bad "an edited data file moves the id" "a copy of the files gave a different id" ;;
        *) _bad "an edited data file moves the id" "editing dictatorHelp did not change it" ;;
    esac

    section "help paging"
    # every -help above already runs through _dictator_page; with stdout not a
    # terminal it must pass straight through, unpaged and unchanged
    a=$(dictator "$C/system/fvSolution" PIMPLE -help); ra=$?
    b=$(DICTATOR_PAGER=cat dictator "$C/system/fvSolution" PIMPLE -help); rb=$?
    eq    "not paged when stdout is not a tty"        "$a" "$b"
    rc_is "help exit status is 0"                     0 "$ra"
    rc_is "DICTATOR_PAGER=cat exit status is 0"       0 "$rb"
    contains "DICTATOR_PAGER=cat still yields the help" "$b" "standard keys:"
    ( _DICTATOR_DIR=/dictator-no-such-dir
      DICTATOR_PAGER=cat dictator "$C/system/controlDict" adjustTimeStep -help >/dev/null 2>&1 )
    rc_is "a failing help still returns non-zero through the pager path" 1 "$?"

    section "_dictator_expand - variable and tilde expansion"
    eq "\$VAR/x"     "$HOME/x"  "$(_dictator_expand '$HOME/x')"
    eq "\${VAR}/x"   "$HOME/x"  "$(_dictator_expand '${HOME}/x')"
    eq "~/x"         "$HOME/x"  "$(_dictator_expand '~/x')"
    eq "no markers"  "a/b/c"    "$(_dictator_expand 'a/b/c')"
    eq "unset var drops to empty" "/x" "$(_dictator_expand '$DICTATOR_NOPE_UNSET/x')"

    section "_dictator_complete - argument 1, the file"
    C="$(fresh)"
    complete_at "dictator $C/system/te"
    reply_suffix "completes a partial filename" "/system/testDict"
    complete_at 'dictator $HO'
    in_reply "completes an env-var prefix" '$HOME/'
    complete_at "dictator -hel"
    in_reply "-hel completes to -help" "-help"
    complete_at "dictator -v"
    in_reply "-v completes to -version" "-version"
    eq "-v completes to -version alone" 1 "${#COMPREPLY[@]}"
    eq "only -help is offered at arg 1" 1 "${#COMPREPLY[@]}"
    complete_at "dictator -"
    in_reply "a bare dash offers -help"    "-help"
    in_reply "a bare dash offers -version" "-version"

    section "_dictator_complete - argument 2, the parameter"
    f="$C/system/testDict"
    complete_at "dictator $f "
    in_reply "empty word offers a plain entry" "scalarEntry"
    in_reply "empty word offers a sub-dict"    "subDict."
    in_reply "empty word offers a quoted-dict parent" "solvers."
    complete_at "dictator $f sub"
    in_reply "partial word narrows to the sub-dict" "subDict."
    complete_at "dictator $f solvers."
    in_reply "stepping into a dict offers its children" "'solvers.p."
    reply_min "stepping into a dict offers several" 3

    # A partial word whose sub-tree holds a name needing quotes is completed
    # with the quote already open, so the next TAB can list those names as
    # OpenFOAM writes them instead of in backslashes.
    complete_at "dictator $f solv"
    in_reply "a quoted sub-tree opens the quote" "'solvers."
    eq "the quote replaces the escaping" 1 "${#COMPREPLY[@]}"
    complete_at "dictator $f sub"
    not_contains "a clean sub-tree stays unquoted" "${COMPREPLY[*]}" "'"
    # already on the line in the old escaped form: still rewritten to the quoted
    # one, and a sole leaf ends the word, so the closing quote goes on too
    complete_at 'dictator '"$f"' solvers.\"alpha.water.*\".nAlphaC'
    in_reply "a sole leaf below a quoted name closes the quote" "'solvers.\"alpha.water.*\".nAlphaCorr'"

    section "_dictator_complete - argument 3, value or -help"
    complete_at "dictator $f scalarEntry -h"
    in_reply "-h completes to -help" "-help"
    eq "only -help is offered" 1 "${#COMPREPLY[@]}"
    complete_at "dictator $f scalarEntry -"
    in_reply "a bare dash offers -help"   "-help"
    in_reply "a bare dash offers -delete" "-delete"
    in_reply "a bare dash offers -rm"     "-rm"
    complete_at "dictator $f scalarEntry -d"
    eq "-d completes to -delete alone" 1 "${#COMPREPLY[@]}"
    in_reply "-d completes to -delete" "-delete"
    complete_at "dictator $f scalarEntry -r"
    eq "-r completes to -rm alone" 1 "${#COMPREPLY[@]}"
    in_reply "-r completes to -rm" "-rm"
    complete_at "dictator $f scalarEntry "
    in_reply "value slot seeds the current value" "3.14159"
    complete_at "dictator $f wordEntry "
    in_reply "value slot seeds a word value" "kOmegaSST"

    section "hostile input - what completion puts on the line stays plain text"
    # Every candidate is read back by the shell as it would be on Enter: it has to
    # come back as one word, equal to the text in the file, with nothing executed.
    # args: <description> <line up to the cursor> <quote to close it with> <expected>
    reads_back() {
        local word n=0 got
        complete_at "$2"
        for word in "${COMPREPLY[@]}"; do
            n=$((n + 1))
            got="$(cd "$C" && eval "set -- $3$word$3" 2>&1 && printf '%s|%s' "$#" "$1")"
            eq "$1" "1|$4" "$got"
        done
        [ "$n" -gt 0 ] || _bad "$1" "nothing was offered"
    }
    C="$(fresh)"; f="$C/hostile"; mkdir "$C/dir"
    export DICTATOR_TEST_DIR="$C/dir"
    for d in "a'\$(touch PWN)'" 'a`touch PWN`' "a'|touch PWN|'" 'a"$(touch PWN)"b' \
             "a'"$'\n'"touch PWN"$'\n'"'" 'a\$(touch PWN)' "\$'a'\$(touch PWN)'" '${x} *'; do
        printf 'k %s;\n' "$d" > "$f"
        reads_back "value [${d//$'\n'/^J}]" "dictator $f k " "" "$d"
        reads_back "  inside double quotes" "dictator $f k \"" '"' "$d"
        case $d in
            *"'"*) complete_at "dictator $f k '"
                   eq "  inside single quotes it is not offered" 0 "${#COMPREPLY[@]}" ;;
            *)     reads_back "  inside single quotes" "dictator $f k '" "'" "$d" ;;
        esac
    done
    for d in "kk'\$(touch\${IFS}PWN)'" 'kk`touch${IFS}PWN`' "\"k'\$(touch PWN);'\"" 'k&touch${IFS}PWN&'; do
        printf '%s 1;\n' "$d" > "$f"
        reads_back "name [$d]" "dictator $f " "" "$d"
        reads_back "  from a partial word" "dictator $f $(printf '%q' "${d:0:1}")" "" "$d"
        reads_back "  inside double quotes" "dictator $f \"" '"' "$d"
    done
    for d in 'x;touch PWN;' 'x$(touch PWN)' "x'\$(touch PWN)'" 'x`touch PWN`' 'x y'; do
        rm -rf "$C/dir"; mkdir -p "$C/dir/$d"; : > "$C/dir/$d/f"
        reads_back "path [$d]" 'dictator $DICTATOR_TEST_DIR/x' "" "$C/dir/$d/"
        complete_at 'dictator $DICTATOR_TEST_DIR/x'
        reads_back "  and the file below it" "dictator ${COMPREPLY[0]}" "" "$C/dir/$d/f"
        contains "  the variable is kept" "${COMPREPLY[0]}" '$DICTATOR_TEST_DIR/'
        # the same without a variable, in each kind of quote, and from a name typed
        # in full but for its end
        reads_back "  without a variable" "dictator $C/dir/" "" "$C/dir/$d/"
        reads_back "  in double quotes" "dictator \"$C/dir/x" '"' "$C/dir/$d/"
        case $d in
            *"'"*) complete_at "dictator '$C/dir/x"
                   eq "  in single quotes it is not offered" 0 "${#COMPREPLY[@]}" ;;
            *)     reads_back "  in single quotes" "dictator '$C/dir/x" "'" "$C/dir/$d/" ;;
        esac
        reads_back "  from a partial name" "dictator $(printf '%q' "$C/dir/${d%?}")" "" "$C/dir/$d/"
        reads_back "  the file below it" "dictator $(printf '%q' "$C/dir/$d/")" "" "$C/dir/$d/f"
    done
    unset DICTATOR_TEST_DIR
    printf 'k a!b;\n' > "$f"
    complete_at "dictator $f k \""
    eq "a ! is not offered where history would expand it" 0 "${#COMPREPLY[@]}"
    COMP_TYPE=42 complete_at "dictator $f "
    eq "insert-completions gets nothing" 0 "${#COMPREPLY[@]}"
    eq "nothing was executed" "" "$(find "$C" -name PWN)"

    section "hostile input - files and their names"
    # awk takes an operand like nx=20/dict for an assignment, and used to read
    # standard input in its place: -add then replaced the file by the new entry
    mkdir "$C/nx=20"; printf 'a 1;\nb 2;\n' > "$C/nx=20/dict"
    OUT="$(cd "$C" && listDictEntries nx=20/dict </dev/null)"
    eq "a path with = is listed" "a b" "$(echo $OUT)"
    (cd "$C" && dictator nx=20/dict a 5 </dev/null >/dev/null)
    eq "a path with = is set in place" "a 5;|b 2;|" "$(tr '\n' '|' < "$C/nx=20/dict")"
    (cd "$C" && deleteDictEntry nx=20/dict a </dev/null)
    eq "a path with = loses only what is deleted" "b 2;|" "$(tr '\n' '|' < "$C/nx=20/dict")"
    for d in -add -rf 'a b' '*' 'x;touch PWN;' "it's"; do
        [ "$d" = -add ] && continue                  # taken by setDictEntry as its option
        printf 'a 1;\nb 2;\n' > "$C/$d"
        (cd "$C" && setDictEntry "$d" a 5 && deleteDictEntry "$d" b) 2>"$WORK/err"
        eq "a file named [$d] can be edited" "a 5;" "$(cat "$C/$d")"
    done
    # the line offered for undoing a deletion gets pasted, so it must be quoted
    OUT="$(cd "$C" && dictator 'x;touch PWN;' a -delete)"
    contains "the restore line quotes the file name" "$OUT" "dictator 'x;touch PWN;' a 5"
    (cd "$C" && eval "${OUT#*restore with: }" >/dev/null)
    eq "and puts the entry back" 5 "$(getDictEntry "$C/x;touch PWN;" a)"
    eq "nothing was executed" "" "$(find "$C" -name PWN)"

    # a symlink left at a guessable temporary name must not be followed
    echo precious > "$C/victim"; mkdir "$C/shared"; printf 'a 1;\nb 2;\n' > "$C/shared/d"
    ln -s ../victim "$C/shared/d.setDictEntry.$$"; ln -s ../victim "$C/shared/d.deleteDictEntry.$$"
    setDictEntry "$C/shared/d" a 5; deleteDictEntry "$C/shared/d" b
    eq "a planted symlink is not followed" precious "$(cat "$C/victim")"
    eq "and the edits were made" "a 5;" "$(cat "$C/shared/d")"
    eq "no temporary file is left behind" 3 "$(ls "$C/shared" | wc -l | tr -d ' ')"

    section "standard values - lookup"
    C="$(fresh)"; f="$C/system/controlDict"
    run _dictator_optionsOf "$f" writeControl
    line_present "a closed list is found"     "$OUT" "adjustableRunTime"
    line_absent  "a closed list has no marker" "$OUT" "..."
    run _dictator_optionsOf "$f" deltaT
    eq "a keyword with no standard set gives nothing" "" "$OUT"
    # the leaf rule reaches a key nested in sub-dicts
    run _dictator_optionsOf "$C/system/fvSolution" solvers.p_rgh.solver
    line_present "the leaf rule finds the list" "$OUT" "PBiCGStab"
    # "mode" and "type" carry a list in some unrelated dictionary; a record from
    # another scope must not be borrowed, or every "type" would draw a warning
    run _dictator_optionsOf "$f" mode
    eq "another dictionary's list is not borrowed (mode)" "" "$OUT"
    run _dictator_optionsOf "$f" type
    eq "another dictionary's list is not borrowed (type)" "" "$OUT"

    section "standard values - completion at the value slot"
    complete_at "dictator $f writeControl "
    in_reply "value slot offers a standard value" "runTime"
    in_reply "value slot offers them all" "adjustableRunTime"
    complete_at "dictator $f writeControl c"
    eq "a partial value narrows the list" 2 "${#COMPREPLY[@]}"
    in_reply "a partial value keeps the match" "clockTime"
    complete_at "dictator $f writeControl zz"
    eq "a value matching nothing offers nothing" 0 "${#COMPREPLY[@]}"
    # what the file holds is not standard just because it is there: beside a
    # closed set it would read as one of the allowed values
    run dictator "$f" writeControl blabla
    complete_at "dictator $f writeControl "
    eq "a closed set offers only itself" 7 "${#COMPREPLY[@]}"
    line_absent "the file's non-standard value is not offered" "$(printf '%s\n' "${COMPREPLY[@]}")" "blabla"
    # a sampled list settles nothing, so the value in the file still belongs
    run dictator "$C/system/fvSolution" smoother nonBlockingGaussSeidel
    complete_at "dictator $C/system/fvSolution smoother "
    in_reply "a sampled list keeps the file's value" "nonBlockingGaussSeidel"
    reply_min "a sampled list still offers the samples" 7

    section "standard values - warning on a non-standard value"
    C="$(fresh)"; f="$C/system/controlDict"
    run dictator "$f" writeControl runTme
    rc_is "a non-standard value still succeeds" 0 "$RC"
    contains "a non-standard value is still written" "$OUT" "Set   writeControl = runTme"
    contains "the warning names the value"  "$ERR" "runTme is not a standard value for writeControl"
    contains "the warning lists the set"    "$ERR" "timeStep | runTime | adjustable"
    run getDictEntry "$f" writeControl ; eq "the write went through" runTme "$OUT"
    run dictator "$f" writeControl runTime
    eq "a standard value is silent" "" "$ERR"
    run dictator "$f" deltaT 0.002
    eq "a keyword with no standard set is silent" "" "$ERR"
    # a list ending in "..." is a sample, so nothing can be judged against it
    run dictator "$C/system/fvSolution" smoother nonBlockingGaussSeidel
    eq "a sampled list warns about nothing" "" "$ERR"
}

# ========================================================================
# driver: run the suite once per awk implementation
# ========================================================================
detect_awks() {
    local want="${DICTATOR_TEST_AWKS:-}" p
    AWK_SPECS=()
    _addawk() { # label  command
        [ -z "$want" ] || case " $want " in *" $1 "*) ;; *) return;; esac
        AWK_SPECS+=("$1=$2")
    }
    _addawk default awk
    p="$(command -v gawk        2>/dev/null)" && _addawk gawk    "$p"
    p="$(command -v mawk        2>/dev/null)" && _addawk mawk    "$p"
    p="$(command -v busybox     2>/dev/null)" && _addawk busybox "$p awk"
    p="$(command -v original-awk 2>/dev/null)" && _addawk bwk    "$p"
}

main() {
    detect_awks
    [ "${#AWK_SPECS[@]}" -gt 0 ] || { echo "run_tests: no awk to test with" >&2; exit 2; }

    printf 'dictator test suite\n'
    printf '  repo:      %s\n' "$ROOT"
    printf '  scratch:   %s\n' "$WORK"
    printf '  awks:      %s\n' "$(for s in "${AWK_SPECS[@]}"; do printf '%s ' "${s%%=*}"; done)"

    local grand_pass=0 grand_fail=0 spec label cmd shim out p f
    for spec in "${AWK_SPECS[@]}"; do
        label="${spec%%=*}"; cmd="${spec#*=}"
        shim=""
        if [ "$label" != default ]; then
            shim="$WORK/shim-$label"; mkdir -p "$shim"
            printf '#!/bin/sh\nexec %s "$@"\n' "$cmd" > "$shim/awk"
            chmod +x "$shim/awk"
        fi

        printf '\n========================================================================\n'
        printf 'awk implementation: %s  (%s)\n' "$label" "$cmd"
        printf '========================================================================\n'

        out="$(
            if [ -n "$shim" ]; then PATH="$shim:$PATH"; hash -r; fi
            printf '  version:   %s\n' "$(awk --version 2>/dev/null | head -1)"
            . "$DICTATOR" >/dev/null 2>&1 || { echo "  (could not source dictator)"; exit 1; }
            pass=0; fail=0
            run_suite
            printf 'SUMMARY %d %d\n' "$pass" "$fail"
        )"

        printf '%s\n' "$out" | grep -v '^SUMMARY'
        set -- $(printf '%s\n' "$out" | sed -n 's/^SUMMARY //p')
        p="${1:-0}"; f="${2:-0}"
        printf '\n  %s: %d passed, %d failed\n' "$label" "$p" "$f"
        grand_pass=$((grand_pass + p)); grand_fail=$((grand_fail + f))
    done

    # The same attacks typed into a real interactive bash, where readline has a say
    if command -v python3 >/dev/null 2>&1; then
        printf '\n========================================================================\n'
        printf 'interactive completion, hostile dictionaries and file names\n'
        printf '========================================================================\n'
        if python3 "$SCRIPT_DIR/fuzzCompletion.py" "$DICTATOR" "${DICTATOR_FUZZ:-600}" "${DICTATOR_FUZZ_SEED:-1}"; then
            grand_pass=$((grand_pass + 1))
        else
            grand_fail=$((grand_fail + 1))
        fi
    else
        printf '\nskipped: the interactive completion test needs python3\n'
    fi

    printf '\n========================================================================\n'
    printf 'TOTAL: %d passed, %d failed\n' "$grand_pass" "$grand_fail"
    printf '========================================================================\n'
    [ "$grand_fail" -eq 0 ]
}

main "$@"
