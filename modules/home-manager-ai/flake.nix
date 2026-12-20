{
  description = "AI agent skill and plugin sources";

  inputs = {
    jail-nix.url = "sourcehut:~alexdavid/jail.nix";

    ponytail = {
      url = "github:DietrichGebert/ponytail?ref=v5.4.0";
      flake = false;
    };

    skills = {
      url = "github:anthropics/skills";
      flake = false;
    };
  };

  outputs =
    { ... }@inputs:
    {
      overlays.default = final: prev: {
        jail-nix = inputs.jail-nix.lib.init final;

        llm-agents = prev.llm-agents // {
          # TODO remove when viewer no longer hardcodes Asia/Shanghai
          open-code-review = prev.llm-agents.open-code-review.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace internal/viewer/server.go \
                --replace-fail "t.In(cstZone)" "t.Local()"
            '';
          });
        };

        skills = {
          ponytail = inputs.ponytail;

          skill-creator = prev.linkFarm "skill-creator" {
            skill-creator = "${inputs.skills}/skills/skill-creator";
          };
        };
      };
    };
}
