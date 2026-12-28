{ config, lib, pkgs, ... }:

let
  currency = "EUR";
  collectionKey = "energy_water-usage";
  summaryModule = ./verto-water-summary.js;
  summaryVersion = builtins.substring 0 12 (builtins.hashFile "sha256" summaryModule);
  # Set this to the Miele washing machine's Water consumption entity ID.
  washingMachineEntity = null;
  meters = [
    {
      kind = "cold";
      name = "Cold water";
      pricePerCubicMeter = "5.95";
      color = "#1976d2";
    }
    {
      kind = "hot";
      name = "Hot water";
      pricePerCubicMeter = "11.40";
      color = "#d32f2f";
    }
  ];
  meterEntity = meter: "sensor.verto_${meter.kind}_water_total";
  costId = meter: "verto_${meter.kind}_water_cost";
  costEntity = meter: "sensor.${costId meter}";

  costSensor = meter: {
    name = "${meter.name} cost";
    unique_id = costId meter;
    default_entity_id = costEntity meter;
    unit_of_measurement = currency;
    device_class = "monetary";
    state_class = "total";
    state = ''
      {% set reading = states('${meterEntity meter}') | float(none) %}
      {% set previous = this.attributes.get('last_reading_litres') | float(none) %}
      {% set total = this.state | float(0) %}
      {% if reading is not none and previous is not none %}
        {# Ignore a lower reading while establishing the new baseline. #}
        {% set litres = [reading - previous, 0] | max %}
        {{ (total + litres * ${meter.pricePerCubicMeter} / 1000) | round(6) }}
      {% else %}
        {{ total }}
      {% endif %}
    '';
    attributes.last_reading_litres = ''
      {{ states('${meterEntity meter}') | float(this.attributes.get('last_reading_litres')) }}
    '';
  };

  periodTotal = name: entity: {
    inherit name entity;
    type = "statistic";
    period = "energy_date_selection";
    collection_key = collectionKey;
    stat_type = "change";
  };

  waterDashboard = (pkgs.formats.yaml { }).generate "water-dashboard.yaml" {
    views = [
      {
        title = "Vesi";
        path = "usage";
        cards = [
          { type = "energy-date-selection"; collection_key = collectionKey; }
          {
            type = "custom:verto-water-summary";
            collection_key = collectionKey;
            meters = map (meter: { entity = meterEntity meter; inherit (meter) color; }) meters;
            washing_machine_entity = washingMachineEntity;
          }
          {
            type = "statistics-graph";
            title = "Daily water use";
            chart_type = "bar";
            period = "day";
            stat_types = [ "change" ];
            energy_date_selection = true;
            collection_key = collectionKey;
            entities = map (meter: { entity = meterEntity meter; inherit (meter) name color; }) meters;
          }
          (periodTotal "Total water cost" "sensor.verto_water_cost")
        ] ++ map (meter: periodTotal "${meter.name} cost" (costEntity meter)) meters;
      }
    ];
  };
in
{
  systemd.services.home-assistant.preStart = lib.mkAfter ''
    ${pkgs.coreutils}/bin/install -Dm644 ${summaryModule} ${
      lib.escapeShellArg "${config.services.home-assistant.configDir}/www/verto-water-summary.js"
    }
  '';

  services.home-assistant.config = {
    energy = {};
    frontend.extra_module_url = [ "/local/verto-water-summary.js?v=${summaryVersion}" ];
    recorder = {};

    lovelace.dashboards.water-usage = {
      mode = "yaml";
      title = "Water";
      icon = "mdi:water";
      show_in_sidebar = true;
      filename = "${waterDashboard}";
    };

    template = [
      {
        triggers = [
          { trigger = "state"; entity_id = map meterEntity meters; }
          { trigger = "homeassistant"; event = "start"; }
        ];
        sensor = map costSensor meters;
      }
      {
        sensor = [
          {
            name = "Total water cost";
            unique_id = "verto_water_cost";
            default_entity_id = "sensor.verto_water_cost";
            unit_of_measurement = currency;
            device_class = "monetary";
            state_class = "total";
            availability = ''
              {{ is_number(states('sensor.verto_cold_water_cost'))
                 and is_number(states('sensor.verto_hot_water_cost')) }}
            '';
            state = ''
              {% set cold = states('sensor.verto_cold_water_cost') | float(0) %}
              {% set hot = states('sensor.verto_hot_water_cost') | float(0) %}
              {{ (cold + hot) | round(6) }}
            '';
          }
        ];
      }
    ];
  };
}
