{ pkgs, ... }:

let
  planEntity = "sensor.roborock_charging_window";
  startEntity = "time.olohuone_saros_10r_huippujen_ulkopuolella_alku";
  endEntity = "time.olohuone_saros_10r_huippujen_ulkopuolella_loppu";
  switchEntity = "switch.olohuone_saros_10r_lataus_huippujen_ulkopuolella";
  robotEntities = [ startEntity endEntity switchEntity ];
  notificationId = "roborock_charging_schedule";
  scheduleMatches = ''
    is_state('${startEntity}', start_time)
       and is_state('${endEntity}', end_time)
       and is_state('${switchEntity}', 'on')
  '';
in
{
  services.home-assistant.config = {
    command_line = [
      {
        sensor = {
          name = "Roborock charging window";
          unique_id = "roborock_charging_window";
          command = "${pkgs.coreutils}/bin/env PYTHONTZPATH=${pkgs.tzdata}/share/zoneinfo SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt ${pkgs.python3}/bin/python3 ${./roborock-charging/charging_window.py}";
          command_timeout = 30;
          scan_interval = 3600;
          value_template = "{{ value_json.date or 'unavailable' }}";
          json_attributes = [ "start" "end" "average_price_ct_kwh" "error" ];
        };
      }
    ];

    "automation roborock charging" = [
      {
        id = "roborock_spot_price_charging";
        alias = "Roborock: schedule charging at the cheapest spot prices";
        mode = "single";
        # Setting the timer can trigger this automation while it is still running.
        max_exceeded = "silent";
        triggers = [
          { trigger = "homeassistant"; event = "start"; id = "refresh"; }
          { trigger = "time"; at = "00:00:00"; id = "refresh"; }
          { trigger = "state"; entity_id = planEntity; }
          # Retry immediately when an entity is enabled or the robot reconnects.
          { trigger = "state"; entity_id = robotEntities; to = null; }
          # Retry when a robot was unavailable or an entity was still disabled.
          { trigger = "time_pattern"; minutes = "/15"; }
        ];
        actions = [
          {
            "if" = [ { condition = "trigger"; id = "refresh"; } ];
            "then" = [ { action = "homeassistant.update_entity"; target.entity_id = planEntity; } ];
          }
          {
            variables = {
              start_time = "{{ state_attr('${planEntity}', 'start') }}";
              end_time = "{{ state_attr('${planEntity}', 'end') }}";
              plan_ready = "{{ is_state('${planEntity}', now().date().isoformat()) }}";
              robot_ready = ''
                {{ has_value('${startEntity}') and has_value('${endEntity}')
                   and has_value('${switchEntity}') }}
              '';
            };
          }
          {
            "if" = [ { condition = "template"; value_template = "{{ plan_ready and robot_ready }}"; } ];
            "then" = [
              {
                "if" = [ { condition = "template"; value_template = "{{ not (${scheduleMatches}) }}"; } ];
                "then" = [
                  {
                    action = "time.set_value";
                    target.entity_id = startEntity;
                    data.time = "{{ start_time }}";
                    continue_on_error = true;
                  }
                  {
                    action = "time.set_value";
                    target.entity_id = endEntity;
                    data.time = "{{ end_time }}";
                    continue_on_error = true;
                  }
                  # Enable only after both time settings are confirmed below.
                  { action = "homeassistant.update_entity"; target.entity_id = [ startEntity endEntity ]; continue_on_error = true; }
                  {
                    "if" = [ {
                      condition = "template";
                      value_template = "{{ is_state('${startEntity}', start_time) and is_state('${endEntity}', end_time) }}";
                    } ];
                    "then" = [ { action = "switch.turn_on"; target.entity_id = switchEntity; continue_on_error = true; } ];
                  }
                  { action = "homeassistant.update_entity"; target.entity_id = robotEntities; continue_on_error = true; }
                ];
              }
              {
                "if" = [ { condition = "template"; value_template = "{{ ${scheduleMatches} }}"; } ];
                "then" = [ { action = "persistent_notification.dismiss"; data.notification_id = notificationId; } ];
                "else" = [ {
                  action = "persistent_notification.create";
                  data = {
                    notification_id = notificationId;
                    title = "Roborock charging schedule failed";
                    message = "Home Assistant could not confirm the Roborock charging window. It will retry within 15 minutes. Check the robot and its off-peak entities.";
                  };
                } ];
              }
            ];
            "else" = [ {
              action = "persistent_notification.create";
              data = {
                notification_id = notificationId;
                title = "Roborock charging schedule unavailable";
                message = ''
                  {% if not plan_ready %}
                  The price sensor does not contain today's plan.
                  - `${planEntity}`: `{{ states('${planEntity}') }}`
                  - Expected date: `{{ now().date().isoformat() }}`
                  - Feed error: {{ state_attr('${planEntity}', 'error') or 'No error details are available. Check the command-line sensor and its entity ID.' }}
                  {% endif %}
                  {% if not robot_ready %}
                  These Roborock entities are unavailable or disabled:
                  {% for entity in ${builtins.toJSON robotEntities} %}
                  {% if not has_value(entity) %}
                  - `{{ entity }}`: `{{ states(entity) }}`
                  {% endif %}
                  {% endfor %}
                  Enable disabled entities in Settings → Devices & services → Entities.
                  Check their entity IDs and the robot's connection if they are already enabled.
                  {% endif %}
                  The existing robot schedule remains unchanged.
                  Price checks run hourly. Robot checks run at least every 15 minutes.
                '';
              };
            } ];
          }
        ];
      }
    ];
  };
}
