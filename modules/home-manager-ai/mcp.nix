{ pkgs, ... }:
{
  programs.mcp = {
    enable = true;

    servers = {
      memories.url = "http://xxlpitu-tier.tailnet:8888/mcp/ai-harness/";

      nixos = {
        command = "${pkgs.mcp-nixos}/bin/mcp-nixos";
        args = [ "--" ];
      };
    };
  };
}
