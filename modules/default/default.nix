{ lib, ... }:
let
  libCustom = import ../../lib.nix { inherit lib; };
in
{
  imports = libCustom.getImports ./.;
}
