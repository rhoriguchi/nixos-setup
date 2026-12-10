{
  lib,
  pkgs,
  ...
}:
let
  cardStyles = {
    "custom:mini-graph-card" = ''
      .header span {
        color: var(--ha-card-header-color) !important;
        font-size: var(--ha-card-header-font-size, 24px) !important;
        font-weight: normal !important;
        opacity: 1 !important;
      }
    '';
  };

  addStyleToCards = map (
    cards:
    lib.pipe cards [
      (
        card:
        card
        // lib.optionalAttrs (lib.hasAttr card.type cardStyles) {
          card_mod.style = cardStyles.${card.type};
        }
      )

      (
        card:
        card
        // lib.optionalAttrs (lib.hasAttr "cards" card) {
          cards = addStyleToCards card.cards;
        }
      )
    ]
  );
in
{
  services = {
    nginx.virtualHosts."home-assistant.00a.ch".locations."/local/".alias = "/run/nginx-hass/";

    home-assistant = {
      customComponents = [ pkgs.home-assistant-custom-components.uix ];

      customLovelaceModules = [
        pkgs.home-assistant-custom-lovelace-modules.battery-state-card
        pkgs.home-assistant-custom-lovelace-modules.fold-entity-row
        pkgs.home-assistant-custom-lovelace-modules.mini-graph-card
      ];

      lovelaceConfig = {
        title = "Home";

        views = [
          {
            title = "Home";
            icon = "mdi:home";

            cards = addStyleToCards [
              {
                type = "custom:mini-graph-card";
                name = "Outdoor temperature";

                hours_to_show = 24 * 7;
                points_per_hour = 2;
                line_width = 3;
                hour24 = true;

                show = {
                  icon = false;
                  fill = false;
                };

                entities = [
                  {
                    name = "Outdoor";
                    entity = "sensor.openweather_current_temperature";
                  }
                ];
              }
              {
                type = "entities";
                title = "Bedroom";

                entities = [
                  {
                    name = "Temperature";
                    entity = "sensor.bedroom_h_t_gen3_temperature";
                  }
                  {
                    name = "Humidity";
                    entity = "sensor.bedroom_h_t_gen3_humidity";
                  }
                ];
              }
              {
                type = "entities";
                title = "Guest room";

                entities = [
                  {
                    name = "Temperature";
                    entity = "sensor.guest_room_h_t_gen3_temperature";
                  }
                  {
                    name = "Humidity";
                    entity = "sensor.guest_room_h_t_gen3_humidity";
                  }
                ];
              }
              {
                type = "entities";
                title = "Kitchen";

                entities = [
                  {
                    name = "Temperature";
                    entity = "sensor.airgradient_one_temperature";
                  }
                  {
                    name = "Humidity";
                    entity = "sensor.airgradient_one_humidity";
                  }
                  {
                    name = "CO2";
                    entity = "sensor.airgradient_one_carbon_dioxide";
                  }
                  {
                    name = "VOC Index";
                    entity = "sensor.airgradient_one_voc_index";
                  }
                  {
                    name = "NOx Index";
                    entity = "sensor.airgradient_one_nox_index";
                  }
                  {
                    name = "PM 1 μm";
                    entity = "sensor.airgradient_one_pm1";
                  }
                  {
                    name = "PM 2.5 μm";
                    entity = "sensor.airgradient_one_pm2_5";
                  }
                  {
                    name = "PM 10 μm";
                    entity = "sensor.airgradient_one_pm10";
                  }
                ];
              }
              {
                type = "entities";
                title = "Office";

                entities = [
                  {
                    name = "Temperature";
                    entity = "sensor.office_vindstyrka_temperature_sensor";
                  }
                  {
                    name = "Humidity";
                    entity = "sensor.office_vindstyrka_humidity_sensor";
                  }
                  {
                    name = "PM 2.5 μm";
                    entity = "sensor.office_vindstyrka_pm2_5_density";
                  }
                ];
              }
              {
                type = "entities";
                title = "Living room";

                entities = [
                  {
                    name = "Temperature";
                    entity = "sensor.living_room_h_t_gen3_temperature";
                  }
                  {
                    name = "Humidity";
                    entity = "sensor.living_room_h_t_gen3_humidity";
                  }
                ];
              }
              {
                type = "entities";
                title = "Reduit";

                entities = [
                  {
                    name = "Temperature";
                    entity = "sensor.reduit_h_t_gen3_temperature";
                  }
                  {
                    name = "Humidity";
                    entity = "sensor.reduit_h_t_gen3_humidity";
                  }
                  {
                    name = "Floor";
                    entity = "binary_sensor.reduit_badring_leak_sensor";
                  }
                ];
              }
              {
                type = "entities";
                title = "Network closet";

                entities = [
                  {
                    name = "Temperature";
                    entity = "sensor.network_closet_h_t_gen3_temperature";
                  }
                  {
                    name = "Humidity";
                    entity = "sensor.network_closet_h_t_gen3_humidity";
                  }
                ];
              }
              {
                type = "entities";
                title = "Lights";

                show_header_toggle = true;

                entities = [
                  {
                    type = "custom:fold-entity-row";
                    head = {
                      name = "Bedroom";
                      entity = "light.group_bedroom";
                    };

                    open = true;

                    entities = [
                      {
                        name = "Nightstand lamp left";
                        entity = "light.bedroom_nightstand_lamp_left";
                      }
                      {
                        name = "Nightstand lamp right";
                        entity = "light.bedroom_nightstand_lamp_right";
                      }
                      {
                        name = "Standing lamp";
                        entity = "light.bedroom_standing_lamp";
                      }
                    ];
                  }
                  {
                    type = "custom:fold-entity-row";
                    head = {
                      name = "Dining room";
                      entity = "light.group_dining_room";
                    };

                    open = true;

                    entities = [
                      {
                        name = "Standing lamp";
                        entity = "light.dining_room_standing_lamp";
                      }
                    ];
                  }
                  {
                    type = "custom:fold-entity-row";
                    head = {
                      name = "Guest room";
                      entity = "light.group_guest_room";
                    };

                    open = true;

                    entities = [
                      {
                        name = "Closet lights";
                        entity = "light.guest_room_closet_lights";
                      }
                    ];
                  }
                  {
                    type = "custom:fold-entity-row";
                    head = {
                      name = "Kitchen";
                      entity = "light.group_kitchen";
                    };

                    open = true;

                    entities = [
                      {
                        name = "Cabinet lights";
                        entity = "light.kitchen_cabinet_lights";
                      }
                    ];
                  }
                  {
                    type = "custom:fold-entity-row";
                    head = {
                      name = "Living room";
                      entity = "light.group_living_room";
                    };

                    open = true;

                    entities = [
                      {
                        name = "Living room standing lamp";
                        entity = "light.living_room_standing_lamp";
                      }
                      {
                        name = "Living room table lamp";
                        entity = "light.living_room_table_lamp";
                      }
                    ];
                  }
                  {
                    type = "custom:fold-entity-row";
                    head = {
                      name = "Office";
                      entity = "light.group_office";
                    };

                    open = true;

                    entities = [
                      {
                        name = "Signe Gradient wall";
                        entity = "light.office_signe_gradient_wall";
                      }
                      {
                        name = "Signe Gradient door";
                        entity = "light.office_signe_gradient_door";
                      }
                      {
                        name = "Monitor light bar";
                        entity = "light.office_monitor_light_bar";
                      }
                    ];
                  }
                  {
                    type = "custom:fold-entity-row";
                    head = {
                      name = "Reduit";
                      entity = "light.group_reduit";
                    };

                    open = true;

                    entities = [
                      {
                        name = "Fugato color spot";
                        entity = "light.reduit_fugato_color_spot";
                      }
                    ];
                  }
                ];
              }
              {
                type = "picture";
                image = "/local/img/wifi-guest-qr.png";
              }
              {
                type = "custom:battery-state-card";
                title = "Battery";

                secondary_info = "";

                filters = { };

                entities = [
                  {
                    entity = "sensor.body_comp_battery";
                    state_map = [
                      {
                        from = "high";
                        to = 100;
                        display = "High";
                      }
                      {
                        from = "medium";
                        to = 50;
                        display = "Medium";
                      }
                      {
                        from = "low";
                        to = 20;
                        display = "Low";
                      }
                    ];
                  }
                ];

                bulk_rename = [
                  {
                    from = "FP5 Battery level";
                    to = "Ryan Fairphone 5";
                  }
                  { from = "iPhone von "; }
                  {
                    from = "Battery Level";
                    to = "iPhone 17 Pro Max";
                  }

                  # Shelly H&T Gen3
                  { from = " H&T Gen3 Battery"; }

                  # Hue Dimmer switch
                  { from = " Dimmer switch Battery"; }

                  # Ikea Badring
                  { from = " Badring Battery"; }

                  # Withings Body Comp
                  {
                    from = "Body Comp Battery";
                    to = "Bathroom 1";
                  }
                ];
                sort.by = "name";

                # TODO HS only show if not power connected
                collapse = [
                  {
                    name = "Phone {range}%";
                    entities = [
                      "sensor.fp5_battery_level"
                      "sensor.iphone_von_sarah_battery_level"
                    ];
                  }
                  {
                    name = "Shelly H&T Gen3 {range}%";
                    entities = [
                      "sensor.bedroom_h_t_gen3_battery"
                      "sensor.guest_room_h_t_gen3_battery"
                      "sensor.living_room_h_t_gen3_battery"
                      "sensor.reduit_h_t_gen3_battery"
                    ];
                  }
                  {
                    name = "Hue Dimmer switche {range}%";
                    entities = [
                      "sensor.bedroom_dimmer_switch_battery"
                      "sensor.living_room_dimmer_switch_battery"
                      "sensor.office_dimmer_switch_battery"
                    ];
                  }
                  {
                    name = "Ikea Badring {range}%";
                    entities = [
                      "sensor.reduit_badring_battery"
                    ];
                  }
                  {
                    name = "Withings Body Comp";
                    entities = [
                      "sensor.body_comp_battery"
                    ];
                  }
                ];
              }
            ];
          }
        ];
      };
    };
  };
}
