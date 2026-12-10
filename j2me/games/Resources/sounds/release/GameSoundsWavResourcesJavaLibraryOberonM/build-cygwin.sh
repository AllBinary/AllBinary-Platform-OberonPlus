#!/usr/bin/env bash

# Compiles the Oberon+ files the Oberon+ converter generated (JavaAsXmlToOberon.xsl): a Java class is an Oberon+ record
# type with type bound procedures. Oberon+ does not allow cyclic imports and Java classes use each other in cycles, so
# the hand written and converted runtime, the Oberon+ sources of the dependencies (META-INF/oberon/src of their jars)
# and this project are joined into one module jprogram.obx by OberonProgramGenerator (it resolves the calls by the kinds
# of their arguments, binds every method to the root record Object and writes the accessors and type tests). OBXMC
# (Oberon+ compiler) type checks it and writes C (-c), which gcc compiles and links with the OBX runtime C.
# OBXMC exits 0 even on errors and prints its diagnostics only with the Qt logging variables set, so its output is
# checked for "error:" and for the C file. A class, method or field the program does not have fails the module
# (Oberon missing class / unresolved / ambiguous).
# The program (generator -clinits) runs the static initializer of every class of this project: an exception one leaves
# is printed ("Oberon static initializer X left exception ...") and dropped, and "Oberon static initializers run: N
# (K left an exception)" must be printed; a crash, a hang (120 s), a runtime part that is not converted or a missing
# count line fails the module.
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

# A deep project folder plus a deep package can pass the Windows 260 character path limit, so the program is made in a
# short temporary copy of the tree
short_tree="$(mktemp -d /tmp/obXXXXXX)"
trap 'rm -rf "$short_tree"' EXIT
cp -R "$tree/." "$short_tree/"
cd "$short_tree" || exit 1
# The classes of this project: the program runs the static initializer of each (jclinitAll)
grep -h -o -E '^\(\*j(class|interface) [A-Za-z0-9_]+' -r --include='*.obx' "$source_dir" | sed 's/^.* //' | sort -u > clinits.txt
generated="$(java "$generator" . jprogram.obx -clinits=clinits.txt -prune)" || { echo "$generated"; exit 1; }
echo "$generated"
# The classes the program has, so an optional dependency adder adds only classes no file defines
grep -h -o -E "^\(\*j(class|interface) [A-Za-z0-9_]+" -r --include='*.obx' . | sed 's/^.* //' | sort -u > "$object_dir/defined.txt"
cp jprogram.obx "$object_dir/"
errors="$(echo "$generated" | grep -c -E '^Oberon (missing class|unresolved|ambiguous):')"

mkdir -p c
"$compiler" "${compiler_flags[@]}" "-out=$(cygpath -w "$PWD/c")" jprogram.obx < /dev/null > obxmc.log 2>&1
cp obxmc.log "$object_dir/"
compile_errors="$(grep -c -E ': error: |terminating because of errors' obxmc.log)"
if [ "$compile_errors" != "0" ] || [ ! -f c/jprogram.c ]; then
    grep -E ': error: ' obxmc.log | head -100
    echo "Oberon+ OBXMC errors: $(grep -c -E ': error: ' obxmc.log) (jprogram.c $( [ -f c/jprogram.c ] && echo written || echo missing))"
    errors=$((errors + compile_errors + 1))
else
    echo "Oberon+ OBXMC: jprogram.obx checked, $(wc -l < jprogram.obx) lines"
    # The C of the program compiled and linked with the OBX runtime C, then run: it runs the static initializer of every
    # class of this project; each exception one leaves is reported and dropped (like Java, where the class stays unusable)
    # and the count line must be printed (a crash, a hang past the timeout or a runtime part that is not converted fails)
    if (cd c && gcc -std=c99 -fwrapv -w -c jprogram.c -o jprogram.o) > gcc.log 2>&1 && cp c/jprogram.o "$object_dir/"; then
        echo "Oberon+ C compiled: jprogram.o"
        # The OBX library C files (Out, Input, MathL, OBX.Runtime...) are the same for every program: their objects are
        # compiled once per content (md5) into a cache folder; OBX.Main.c includes jprogram.h, so it is compiled each time
        runtime_c="$(cd c && ls *.c | grep -v -E '^(jprogram|OBX\.Main)\.c$' | tr '\n' ' ')"
        runtime_key="$(cd c && cat $runtime_c $(ls *.h | grep -v '^jprogram\.h$') | md5sum | cut -c1-16)"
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
        if [ -f "$runtime_cache/done" ] && (cd c && gcc -std=c99 -fwrapv -w OBX.Main.c "$runtime_cache"/*.o jprogram.o -lm -o allbinary_oberon_clinits.exe) >> link.log 2>&1; then
            (cd c && timeout 120 stdbuf -oL ./allbinary_oberon_clinits.exe < /dev/null) > run.log 2>&1
            run_status=$?
            cp run.log "$object_dir/clinits_run.log"
            grep -E '^Oberon static initializer(s run:)? ' run.log
            if ! grep -q -E '^Oberon static initializers run: [0-9]+ \([0-9]+ left an exception\)' run.log; then
                tail -20 run.log
                echo "Oberon static initializers: no count line (run exit $run_status)"
                errors=$((errors + 1))
            elif grep -q -E 'Oberon\+ runtime: not converted|^HALT\(' run.log; then
                grep -E 'Oberon\+ runtime: not converted|^HALT\(' run.log | sort | uniq -c | head -20
                echo "Oberon static initializers: a runtime part that is not converted ran"
                errors=$((errors + 1))
            fi
        else
            head -40 link.log
            errors=$((errors + 1))
        fi
    else
        head -40 gcc.log
        errors=$((errors + 1))
    fi
fi
if [ "$errors" = "0" ]; then
    echo "Oberon+ compiled: $artifact"
    exit 0
fi
echo "Oberon+ errors: $errors"
echo "Oberon+ build failed: $artifact" >&2
if [ "$fail_on_error" = "true" ]; then
    exit 1
fi
exit 0
