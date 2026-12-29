# Which job of CI runs which release test, from the sources alone: { job = [ module ]; }.
#
# A release test is a build of the module with all that it imports. Those that reach most of a program take
# minutes and gigabytes each, and a job gets two of them. The others are quick, and which job has one follows
# from its name, so that a new one leaves the rest where their results are kept.
{ lib }:
{
  # The modules, { name = text; }, and the names of those with tests.
  texts,
  tests,
  # How the jobs are called: name-1, name-2.
  name,
}:
let
  imports = lib.mapAttrs (
    _: text:
    lib.concatLists (
      lib.filter lib.isList (builtins.split "\nimport ([A-Z][A-Za-z0-9_.]*)" "\n${text}")
    )
  ) texts;

  reach =
    test:
    lib.foldl' (sum: module: sum + lib.stringLength texts.${module.key}) 0 (
      builtins.genericClosure {
        startSet = [ { key = test; } ];
        operator =
          module: map (key: { inherit key; }) (lib.filter (key: texts ? ${key}) imports.${module.key});
      }
    );

  parted = lib.partition (test: reach test > 200 * 1000) tests;
  large = parted.right;
  small = parted.wrong;

  count = lib.max ((lib.length large + 1) / 2) ((lib.length small + 39) / 40);
  jobs = lib.genList (at: "${name}-${toString (at + 1)}") count;

  # Two jobs ask for a test, and the one with the smaller hash has it. A job more takes only its share.
  jobOf =
    test:
    let
      hash = job: builtins.hashString "sha256" (job + test);
    in
    lib.foldl' (best: job: if hash job < hash best then job else best) (lib.head jobs) jobs;
in
lib.zipAttrsWith (_: lib.concatLists) (
  lib.imap0 (at: test: { ${lib.elemAt jobs (lib.mod at count)} = [ test ]; }) large
  ++ map (test: { ${jobOf test} = [ test ]; }) small
)
