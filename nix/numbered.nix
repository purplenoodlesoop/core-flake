# The part of an APK's number that no standard tool does. lib/android.nix takes the same program.
{ kelp, ... }:
{
  numbered = kelp {
    src = ../packages/numbered;
    main = "Main";
  };
}
