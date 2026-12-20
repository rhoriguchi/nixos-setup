{ lib, ... }:
let
  libCustom = import ../../lib.nix { inherit lib; };
in
{
  imports = libCustom.getImports ./.;

  home.stateVersion = "26.11";

  news.display = "silent";

  manual = {
    html.enable = false;
    json.enable = false;
    manpages.enable = false;
  };
}
