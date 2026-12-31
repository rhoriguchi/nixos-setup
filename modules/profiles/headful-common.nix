{ pkgs, ... }:
{
  networking.dhcpcd.wait = "background";

  environment.systemPackages = [
    pkgs.baobab
    pkgs.discord
    pkgs.ghostty
    pkgs.glow
    pkgs.gnome-calculator
    pkgs.loupe
    pkgs.obsidian
    pkgs.pavucontrol
    pkgs.qbittorrent
    pkgs.rustdesk-flutter
    pkgs.signal-desktop
    pkgs.snapshot
    pkgs.whatsapp-electron
    pkgs.wl-clipboard
    pkgs.wpa_supplicant_gui
  ];

  programs = {
    firefox.enable = true;
    vlc.enable = true;
  };
}
