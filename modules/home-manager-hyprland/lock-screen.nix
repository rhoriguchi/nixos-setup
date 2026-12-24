{
  colors,
  config,
  lib,
  libCustom,
  osConfig,
  pkgs,
  ...
}:
{
  programs.hyprlock = {
    enable = true;

    package = pkgs.hyprlock.overrideAttrs (oldAttrs: {
      postPatch = (oldAttrs.postPatch or "") + ''
        substituteInPlace src/core/hyprlock.cpp \
          --replace-fail 'SYM == XKB_KEY_u || SYM == XKB_KEY_BackSpace || SYM == XKB_KEY_a' '${
            lib.concatStringsSep " || " [
              "SYM == XKB_KEY_BackSpace"
              "SYM == XKB_KEY_c"
              "SYM == XKB_KEY_C"
              "SYM == XKB_KEY_u"
              "SYM == XKB_KEY_U"
            ]
          }'
      '';
    });

    settings = {
      background = {
        path = "${pkgs.wallpaper}/share/icons/hicolor/3840x2160/apps/wallpaper.jpg";

        blur_size = 4;
        blur_passes = 3;
        contrast = 1.3;
        vibrancy_darkness = 0.0;
      };

      label = [
        # Time
        {
          text = "cmd[update:200] date +'%H:%M:%S'";
          color = "rgb(${lib.removePrefix "#" colors.normal.white})";
          font_size = 100;
          font_family = config.gtk.font.name;

          position = "0, 95";
        }

        # Date
        {
          text = "cmd[update:1000] date +'%A, %B %d'";
          color = "rgb(${lib.removePrefix "#" colors.normal.white})";
          font_size = 20;
          font_family = config.gtk.font.name;

          position = "0, 0";
        }

        # Caps Lock indicator
        {
          text = "cmd[update:500] ${
            lib.concatStringsSep " | " [
              "${config.wayland.windowManager.hyprland.package}/bin/hyprctl devices -j"
              "${pkgs.jq}/bin/jq -r 'if ([.keyboards[].capsLock] | any) then \"Caps Lock\" else \"\" end'"
            ]
          }";
          color = "rgb(${lib.removePrefix "#" colors.normal.white})";
          font_size = 16;
          font_family = config.gtk.font.name;

          halign = "center";
          valign = "bottom";
          position = "0, 110";
        }
      ];

      input-field = {
        size = "250, 50";
        outline_thickness = 3;
        outer_color = "rgba(${lib.removePrefix "#" colors.extra.terminal.border}66)";
        inner_color = "rgba(${lib.removePrefix "#" colors.extra.terminal.background}66)";

        font_color = "rgb(${lib.removePrefix "#" colors.normal.white})";
        check_color = "rgb(${lib.removePrefix "#" colors.normal.green})";
        fail_color = "rgb(${lib.removePrefix "#" colors.normal.red})";
        placeholder_text = "<i>Password...</i>";
        fade_on_empty = true;

        dots_size = 0.2;
        dots_spacing = 0.64;
        dots_center = true;

        hide_input = false;

        position = "0, 150";
        valign = "bottom";
      };
    };
  };

  wayland.windowManager.hyprland.settings.bind = [
    (libCustom.hyprland.mkExecBindRule {
      mods = "SUPER";
      key = "L";
      command = "${osConfig.systemd.package}/bin/loginctl lock-session";
    })
  ];
}
