#!/usr/bin/env bash

# Compiles the Oberon+ files the Oberon+ converter generated (OberonFromJavaParserConverter: JavaAsXmlToOberon.xsl over
# JavaAsXmlToOberonCore.xsl): a Java class is an Oberon+ record type with type bound procedures. Oberon+ does not allow
# cyclic imports and Java classes use each other in cycles, so the hand written and converted runtime, the Oberon+ sources
# of the dependencies (META-INF/oberon/src of their jars) and this project are joined into one module jprogram.obx by
# OberonProgramGenerator (OberonProgramResolver resolves the calls by the kinds of their arguments, binds every method to
# the root record Object and writes the accessors and type tests; then every Java array index is checked with jr_ix). OBXMC
# (Oberon+ compiler) type checks it and writes C (-c), which gcc compiles and links with the OBX runtime C. OBXMC exits 0
# even on errors and prints its diagnostics only with the Qt logging variables set, so its output is checked for "error:"
# and for the C file. A class, method or field the program does not have fails the module (Oberon missing class /
# unresolved / ambiguous).
# The program (generator -clinits -prune: only the files the project classes reach) runs the static initializer of every
# class of this project: a Java exception one leaves is printed ("Oberon static initializer X left exception ...") and
# dropped.
# Oberon+ integration s1 (2026-12-17, the Teal/C3/Factor/Component Pascal/Oberon-2 run check standard): the generator's
# output goes to a file and its own exit status is checked; it must print "Oberon static initializers to run: N" and the
# random key line of this generation. The module passes only when the generator, OBXMC (no error, the C written), gcc
# (compile and link) and the program exit 0 and the last two non-empty run lines (CR stripped) are exactly
# "Oberon static initializers key: <key>" and "Oberon static initializers run: N (K left an exception)" with K = the
# exception report lines printed, each of them a Java exception. A crash or trap, a HALT, an exit inside an initializer, a
# RAISE of something that is not a Java object, a hang (OB_RUN_TIMEOUT, default 120 s), a runtime part that is not
# converted or a missing or fake count line fails the module. No retries.
# This project's sources are written to <output>/src.
# Arguments: source_dir output_dir object_dir dependency_dir runtime_dir compiler "flags" artifactId fail_on_error

set -uo pipefail

export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"
export LC_ALL=C
export QT_FORCE_STDERR_LOGGING=1 QT_LOGGING_TO_CONSOLE=1

source_dir="$(cygpath -u "$1")"
output_dir="$(cygpath -u "$2")"
object_dir="$(cygpath -u "$3")"
dependency_dir="$(cygpath -u "$4")"
runtime_dir="$(cygpath -u "$5")"
compiler="$(cygpath -u "$6")"
read -r -a compiler_flags <<< "${7:-}"
artifact="$8"
fail_on_error="${9:-true}"
generator="G:/mnt/bc/mydev/work/allbinary_src/JavaAsXmlToLanguageLibraryM/src/main/java/org/allbinary/converter/oberon/OberonProgramGenerator.java"

if [ ! -d "$source_dir" ]; then
    echo "No Oberon+ sources: $source_dir"
    exit 0
fi

rm -rf "$output_dir" "$object_dir"
tree="$object_dir/tree"
mkdir -p "$output_dir/src" "$output_dir/modules/$artifact" "$tree"
cp -R "$source_dir/." "$output_dir/src/"
# The sources again under modules/<artifactId>: all dependency jars are unpacked into one folder, so a class two modules
# have (a platform variant and its No*/Null*/None* stub) is only told apart there
cp -R "$source_dir/." "$output_dir/modules/$artifact/"
# The runtime's .obx files with their folders: one cp --parents per xargs batch (2026-12-09 speed: was a mkdir and a cp
# per file, ~12 s)
(cd "$runtime_dir" && find . -name '*.obx' -print0 | xargs -0 -r sh -c 'mkdir -p "$0" && exec cp --parents -t "$0" "$@"' "$tree/runtime")
if [ -d "$dependency_dir/src" ]; then
    mkdir -p "$tree/project"
    cp -R "$dependency_dir/src/." "$tree/project/"
fi
# A file more dependency modules have: the one of a module that is not a No*/Null*/None* stub, else the one with more
# procedures (a superset satisfies code written against the smaller one), as for Goose and Modula-2
if [ -d "$dependency_dir/modules" ]; then
    perl -e '
        use strict;
        my ($modules, $target) = @ARGV;
        my %candidates;
        opendir(my $dir, $modules) or exit 0;
        my @names = sort grep { !/^\./ && -d "$modules/$_" } readdir($dir);
        closedir($dir);
        for my $module (@names) {
            my @stack = ("");
            while (@stack) {
                my $relative = shift @stack;
                my $path = $relative eq "" ? "$modules/$module" : "$modules/$module/$relative";
                if (-d $path) {
                    opendir(my $sub, $path) or next;
                    push @stack, map { $relative eq "" ? $_ : "$relative/$_" } grep { !/^\./ } readdir($sub);
                    closedir($sub);
                } elsif ($relative =~ /\.obx$/) {
                    push @{$candidates{$relative}}, $module;
                }
            }
        }
        sub stub { return $_[0] =~ /^(No|Null|None)[A-Z]/ ? 1 : 0; }
        sub members {
            my ($file) = @_;
            open(my $in, "<", $file) or return 0;
            my $count = 0;
            while (my $line = <$in>) { $count++ if $line =~ /^PROCEDURE /; }
            close($in);
            return $count;
        }
        for my $relative (sort keys %candidates) {
            my @list = @{$candidates{$relative}};
            next if @list < 2;
            my $best = $list[0];
            for my $module (@list[1..$#list]) {
                my ($a, $b) = (stub($best), stub($module));
                if ($a != $b) {
                    $best = $module if $a;
                } elsif (members("$modules/$module/$relative") > members("$modules/$best/$relative")) {
                    $best = $module;
                }
            }
            print "Oberon+ duplicate file $relative: using $best (of @list)\n";
            system("cp", "$modules/$best/$relative", "$target/$relative");
        }
    ' "$dependency_dir/modules" "$tree/project"
fi
mkdir -p "$tree/project"
cp -R "$source_dir/." "$tree/project/"
echo "Oberon+ files: $(find "$source_dir" -type f -name '*.obx' | wc -l)"

failed() {
    echo "Oberon+ build failed: $artifact" >&2
    if [ "$fail_on_error" = "true" ]; then
        exit 1
    fi
    exit 0
}

# A deep project folder plus a deep package can pass the Windows 260 character path limit, so the program is made in a
# short temporary copy of the tree
short_tree="$(mktemp -d /tmp/obXXXXXX)"
trap 'rm -rf "$short_tree"' EXIT
cp -R "$tree/." "$short_tree/"
cd "$short_tree" || exit 1
# The classes of this project: the program runs the static initializer of each (jclinitAll)
grep -h -o -E '^\(\*j(class|interface) [A-Za-z0-9_]+' -r --include='*.obx' "$source_dir" | grep -o -E '[A-Za-z0-9_]+$' | sort -u > clinits.txt
# The generator's output to a file and its own exit status (-Dallbinary.check names this check's processes)
generator_status=0
java -Xmx3g -Xss64m -Dallbinary.check=oberon "$generator" . jprogram.obx -clinits=clinits.txt -prune > "$object_dir/generator.out" 2>&1 || generator_status=$?
generated="$(tr -d '\r' < "$object_dir/generator.out")"
echo "$generated"
if [ "$generator_status" != "0" ] || [ ! -f jprogram.obx ]; then
    echo "Oberon+ generator failed: exit $generator_status"
    failed
fi
to_run="$(echo "$generated" | grep -E '^Oberon static initializers to run: [0-9]+$' | grep -o -E '[0-9]+$' | head -1)"
run_key="$(echo "$generated" | grep -E '^Oberon static initializers key: [0-9a-f]{32}$' | grep -o -E '[0-9a-f]{32}$' | head -1)"
# The classes the program has, so an optional dependency adder adds only classes no file defines
grep -h -o -E "^\(\*j(class|interface) [A-Za-z0-9_]+" -r --include='*.obx' . | grep -o -E '[A-Za-z0-9_]+$' | sort -u > "$object_dir/defined.txt"
cp jprogram.obx "$object_dir/"
errors="$(echo "$generated" | grep -c -E '^Oberon (missing class|unresolved|ambiguous):')"
problem() {
    echo "Oberon+ $1"
    errors=$((errors + 1))
}
[ -n "$to_run" ] || problem "generator printed no to-run count"
[ -n "$run_key" ] || problem "generator printed no run key"

mkdir -p c
"$compiler" "${compiler_flags[@]}" "-out=$(cygpath -w "$PWD/c")" jprogram.obx < /dev/null > obxmc.log 2>&1
cp obxmc.log "$object_dir/"
compile_errors="$(grep -c -E ': error: |terminating because of errors' obxmc.log)"
reports=0
if [ "$compile_errors" != "0" ] || [ ! -f c/jprogram.c ]; then
    grep -E ': error: ' obxmc.log | head -100
    problem "OBXMC errors: $(grep -c -E ': error: ' obxmc.log) (jprogram.c $( [ -f c/jprogram.c ] && echo written || echo missing))"
else
    echo "Oberon+ OBXMC: jprogram.obx checked, $(wc -l < jprogram.obx) lines"
    # The C of the program compiled and linked with the OBX runtime C, then run: it runs the static initializer of every
    # class of this project; each Java exception one leaves is reported and dropped (like Java, where the class stays
    # unusable); the define only names this check's cc1 processes. The C of a big program (SWT: 5.6 million lines, 300 MB)
    # took cc1 past 3.4 GB; a smaller garbage collector threshold keeps it near 2.8 GB (Oberon-2 integration s1)
    if (cd c && gcc -std=c99 -fwrapv -w -DALLBINARY_OBERON_CHECK --param ggc-min-expand=10 --param ggc-min-heapsize=65536 -c jprogram.c -o jprogram.o) > gcc.log 2>&1 && cp c/jprogram.o "$object_dir/"; then
        echo "Oberon+ C compiled: jprogram.o"
        # The OBX library C files (Out, Input, MathL, OBX.Runtime...) are the same for every program: their objects are
        # compiled once per content (md5) into a cache folder; OBX.Main.c includes jprogram.h, so it is compiled each time
        runtime_c="$(cd c && ls *.c | grep -v -E '^(jprogram|OBX\.Main)\.c$' | tr '\n' ' ')"
        runtime_sum="$(cd c && cat $runtime_c $(ls *.h | grep -v '^jprogram\.h$') | md5sum)"
        runtime_key="${runtime_sum:0:16}"
        runtime_cache="$(cygpath -m /tmp)/allbinary_oberon_runtime_objects/$runtime_key"
        if [ ! -f "$runtime_cache/done" ]; then
            runtime_build="$runtime_cache.$$"
            rm -rf "$runtime_build" && mkdir -p "$runtime_build"
            if (cd c && for f in $runtime_c; do gcc -std=c99 -fwrapv -w -c "$f" -o "$runtime_build/${f%.c}.o" || exit 1; done) >> link.log 2>&1; then
                touch "$runtime_build/done"
                mkdir -p "$(dirname "$runtime_cache")"
                mv "$runtime_build" "$runtime_cache" 2>/dev/null || rm -rf "$runtime_build"
            fi
        fi
        if [ -f "$runtime_cache/done" ] && (cd c && gcc -std=c99 -fwrapv -w OBX.Main.c "$runtime_cache"/*.o jprogram.o -lm -o allbinary_oberon_clinits.exe) >> link.log 2>&1 && [ -f c/allbinary_oberon_clinits.exe ]; then
            (cd c && timeout -k 10 "${OB_RUN_TIMEOUT:-120}" stdbuf -oL ./allbinary_oberon_clinits.exe < /dev/null) > run.log 2>&1
            run_status=$?
            tr -d '\r' < run.log > run_lf.log
            cp run_lf.log "$object_dir/clinits_run.log"
            # Every report line, then the other lines (at most 200)
            grep -E '^Oberon static initializer [A-Za-z0-9_]+ left exception ' run_lf.log
            grep -v -E '^Oberon static initializer [A-Za-z0-9_]+ left exception ' run_lf.log | head -200
            [ "$run_status" = "0" ] || problem "program exit $run_status (124: timeout ${OB_RUN_TIMEOUT:-120} s)"
            if grep -q -E 'runtime: not converted|HALT' run_lf.log; then
                problem "a runtime part that is not converted ran or a HALT"
            fi
            # Only Java exceptions are reported and dropped: a RAISE of something else fails
            if grep -q -F '(not a Java exception)' run_lf.log; then
                problem "an initializer left something that is not a Java exception"
            fi
            # The Java exceptions the initializers left (K, the first line of each report) and the last two non-empty
            # lines: exactly the key line of this generation and the count line with N = to-run and K = the reports
            reports="$(grep -c -E '^Oberon static initializer [A-Za-z0-9_]+ left exception ' run_lf.log)"
            last_two="$(grep -v -E '^[[:space:]]*$' run_lf.log | tail -n 2)"
            expected_two="Oberon static initializers key: $run_key
Oberon static initializers run: $to_run ($reports left an exception)"
            if [ -z "$run_key" ] || [ -z "$to_run" ] || [ "$last_two" != "$expected_two" ]; then
                problem "the last two run lines are not the key line and \"Oberon static initializers run: $to_run ($reports left an exception)\""
            fi
        else
            head -40 link.log
            problem "link failed"
        fi
    else
        head -40 gcc.log
        problem "C compile failed"
    fi
fi
if [ "$errors" = "0" ]; then
    echo "Oberon+ run checked: $artifact $to_run ($reports left an exception)"
    echo "Oberon+ compiled: $artifact"
    exit 0
fi
echo "Oberon+ errors: $errors"
failed
