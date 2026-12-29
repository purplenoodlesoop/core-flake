{ kelp, ... }:
{
  hello = kelp {
    src = ../src;
    main = "Main";
  };
}
