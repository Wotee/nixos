{ ... }:

let
  cycleSensor = "sensor.keittio_tiskikone_current_cycle";
  statusSensor = "sensor.keittio_tiskikone_current_status";
  completionEvent = "event.keittio_tiskikone_notification";
  runningStates = [ "running" "rinsing" "drying" "pause" ];

  countKey = "dishwasher_cycles_since_clean";
  countEntity = "counter.${countKey}";
  activeCycleKey = "dishwasher_active_cycle";
  activeCycleEntity = "input_select.${activeCycleKey}";
  reminderId = "dishwasher_machine_clean_due";

  forgetCycle = {
    action = "input_select.select_option";
    target.entity_id = activeCycleEntity;
    data.option = "idle";
  };
in
{
  services.home-assistant.config = {
    counter.${countKey} = {
      name = "Dishwasher cycles since Machine Clean";
      icon = "mdi:dishwasher";
      initial = 7;
      minimum = 0;
      restore = true;
    };

    input_select.${activeCycleKey} = {
      name = "Dishwasher active cycle";
      options = [ "idle" "wash" "machine_clean" ];
    };

    "automation dishwasher" = [
      {
        id = "dishwasher_count_completed_cycles";
        alias = "Dishwasher: count completed cycles";
        mode = "queued";
        triggers = [
          { trigger = "state"; entity_id = statusSensor; to = runningStates; id = "track"; }
          { trigger = "state"; entity_id = cycleSensor; not_to = [ "unknown" "unavailable" ]; id = "track"; }
          { trigger = "state"; entity_id = statusSensor; to = [ "cancel" "error" ]; id = "cancel"; }
          { trigger = "state"; entity_id = statusSensor; to = "end"; id = "finished"; }
          { trigger = "state"; entity_id = completionEvent; not_to = [ "unknown" "unavailable" ]; id = "notification"; }
        ];

        variables = {
          cycle = "{{ states('${cycleSensor}') }}";
          status = "{{ states('${statusSensor}') }}";
        };

        actions = [
          {
            choose = [
              {
                # ThinQ can clear the selected program before it reports completion.
                conditions = [ {
                  condition = "template";
                  value_template = ''
                    {{ trigger.id == 'track' and status in ${builtins.toJSON runningStates}
                       and cycle not in ['unknown', 'unavailable'] }}
                  '';
                } ];
                sequence = [ {
                  action = "input_select.select_option";
                  target.entity_id = activeCycleEntity;
                  data.option = "{{ 'machine_clean' if cycle == 'machine_clean' else 'wash' }}";
                } ];
              }
              {
                conditions = [ { condition = "trigger"; id = "cancel"; } ];
                sequence = [ forgetCycle ];
              }
              {
                conditions = [
                  {
                    condition = "template";
                    # Ignore the last notification when the event entity restores it.
                    value_template = ''
                      {{ trigger.id == 'finished' or (
                           trigger.id == 'notification'
                           and trigger.to_state.attributes.get('event_type') == 'cleaning_is_complete'
                           and as_timestamp(trigger.to_state.state, 0) >= as_timestamp(trigger.to_state.last_changed) - 5
                         ) }}
                    '';
                  }
                  { condition = "state"; entity_id = activeCycleEntity; state = [ "wash" "machine_clean" ]; }
                ];
                sequence = [
                  {
                    "if" = [ { condition = "state"; entity_id = activeCycleEntity; state = "machine_clean"; } ];
                    "then" = [
                      { action = "counter.set_value"; target.entity_id = countEntity; data.value = 0; }
                      { action = "persistent_notification.dismiss"; data.notification_id = reminderId; }
                    ];
                    "else" = [ { action = "counter.increment"; target.entity_id = countEntity; } ];
                  }
                  # Consume the cycle once even if ThinQ reports both completion signals.
                  forgetCycle
                ];
              }
            ];
          }
        ];
      }
      {
        id = "dishwasher_machine_clean_reminder";
        alias = "Dishwasher: Machine Clean reminder";
        triggers = [ { trigger = "numeric_state"; entity_id = countEntity; above = 29; } ];
        actions = [ {
          action = "persistent_notification.create";
          data = {
            notification_id = reminderId;
            title = "Dishwasher: Machine Clean due";
            message = "The dishwasher completed 30 cycles since the last Machine Clean.";
          };
        } ];
      }
    ];
  };
}
