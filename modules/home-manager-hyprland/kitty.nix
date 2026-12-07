{
  programs.kitty = {
    enable = true;

    package = null;

    shellIntegration = {
      enableBashIntegration = true;
      enableFishIntegration = true;
      enableZshIntegration = true;
    };

    settings.confirm_os_window_close = -0;
  };
}
