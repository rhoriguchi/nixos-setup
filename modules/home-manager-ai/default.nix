{ lib, ... }:
{
  imports = [
    ./antigravity.nix
    ./claude.nix
    ./mcp.nix
    ./oh-my-pi.nix
    ./open-code-review.nix
    ./vscode.nix
  ];

  options.programs.llm.apiKeyFile = lib.mkOption {
    type = lib.types.path;
  };
}
