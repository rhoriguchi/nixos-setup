{ lib, ... }:
{
  # TODO HS notify firmware update

  # TODO HS get entity id automatically also check if power connected
  services.home-assistant.config.automation =
    lib.pipe
      (
        (lib.map
          (entity_id: {
            trigger = "numeric_state";
            inherit entity_id;
            below = 11;
          })
          [
            "sensor.bedroom_dimmer_switch_battery"
            "sensor.bedroom_h_t_gen3_battery"
            "sensor.guest_room_h_t_gen3_battery"
            "sensor.living_room_dimmer_switch_battery"
            "sensor.living_room_h_t_gen3_battery"
            "sensor.office_dimmer_switch_battery"
            "sensor.reduit_badring_battery"
            "sensor.reduit_h_t_gen3_battery"
          ]
        )
        ++ [
          {
            trigger = "state";
            entity_id = "sensor.body_comp_battery";
            to = "low";
          }
        ]
      )
      [
        (lib.map (trigger: {
          alias = "Low Battery Discord notification ${trigger.entity_id}";
          triggers = [ trigger ];
          conditions = [
            {
              condition = "template";
              value_template = "{{ this.attributes.last_triggered is none or now() - this.attributes.last_triggered > timedelta(days=1) }}";
            }
          ];
          actions = [
            {
              action = "notify.home_assistant_bot";
              data = {
                message = "{{ trigger.to_state.name | regex_replace(' battery', '', ignorecase=True) }} has low battery (10% or less)";
                target = [ "1285383628527763579" ];
              };
            }
          ];
        }))
        (
          automations:
          automations
          ++ [
            {
              alias = "Reduit leak detected Discord notification";
              mode = "single";
              triggers = [
                {
                  trigger = "time_pattern";
                  seconds = "/30";
                }
              ];
              conditions = [
                {
                  condition = "state";
                  entity_id = "binary_sensor.reduit_badring_leak_sensor";
                  state = "on";
                  for.seconds = 30;
                }
              ];
              actions = [
                {
                  action = "notify.home_assistant_bot";
                  data = {
                    message = "Reduit Badring has detected a leak";
                    target = [ "1285383628527763579" ];
                  };
                }
              ];
            }
          ]
        )
      ];
}
