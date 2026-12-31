{ lib, ... }:
{
  programs.mission-center.enable = true;

  programs.dconf.profiles.user.databases = [
    {
      settings."io/missioncenter/MissionCenter" = {
        performance-page-cpu-graph = lib.gvariant.mkInt32 2;
        performance-page-network-use-bytes = false;
      };
    }
  ];
}
