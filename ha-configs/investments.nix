{ config, lib, pkgs, ... }:

let
  baselineDate = "2026-12-29";
  balanceKey = "mandatum_bonus_80_starting_balance";
  balanceEntity = "input_number.${balanceKey}";
  feedEntity = "sensor.mandatum_bonus_80_quote";
  quoteEntity = "sensor.mandatum_bonus_80_last_quote";
  valueEntity = "sensor.mandatum_bonus_80_estimated_value";
  dateEntity = "sensor.mandatum_bonus_80_valuation_date";
  readFeed = "{% set feed = states('${feedEntity}') | from_json({}) %}";
  readQuote = "{% set quote = state_attr('${quoteEntity}', 'quote') or {} %}";
  graphModule = ./investments-history-graph.js;
  graphVersion = builtins.substring 0 12 (builtins.hashFile "sha256" graphModule);

  investmentsDashboard = (pkgs.formats.yaml { }).generate "investments-dashboard.yaml" {
    views = [
      {
        title = "Investments";
        path = "overview";
        cards = [
          {
            type = "markdown";
            title = "Nordea";
            content = ''
              {% set accounts = integration_entities('enablebanking')
                | select('is_state_attr', 'aspsp', 'Nordea') | sort %}
              {% for account in accounts %}
              {% if accounts | length > 1 %}
              ### Account {{ loop.index }}
              {% endif %}
              {% if is_number(states(account)) %}
              **{{ states(account, rounded=True, with_unit=True) }}**

              {% set updated = state_attr(account, 'last_success_at') | as_datetime(none) %}
              {% if updated %}
              Last updated: {{ as_local(updated).strftime('%d.%m.%Y %H:%M') }}.
              {% endif %}
              {% if state_attr(account, 'stale') or state_attr(account, 'last_error') %}

              This balance may be out of date.
              {% endif %}
              {% else %}
              Balance unavailable.
              {% endif %}
              {% else %}
              No Nordea balance is available.
              {% endfor %}
            '';
          }
          {
            type = "markdown";
            title = "Mandatum Bonus 80";
            content = ''
              ${readFeed}
              ${readQuote}
              {% if is_number(states('${valueEntity}')) %}
              **{{ states('${valueEntity}', with_unit=True) }}** — estimated value as of {{ quote.date }}.

              {% if feed != quote %}
              Mandatum did not provide a usable update. This estimate may be out of date.
              {% else %}
              Mandatum's published prices may lag your account balance.
              {% endif %}
              {% elif states('${balanceEntity}') | float(0) > 0 %}
              **{{ states('${balanceEntity}', with_unit=True) }}** — starting balance as of ${baselineDate}.

              This balance may be out of date. The estimate needs Mandatum's unit price for ${baselineDate}.
              {% else %}
              Enter the balance for ${baselineDate} below.
              {% endif %}
            '';
          }
          {
            type = "entities";
            entities = [
              { entity = dateEntity; name = "Latest known price date"; }
              { entity = balanceEntity; name = "Starting balance (${baselineDate})"; }
            ];
          }
          {
            type = "custom:investments-history-graph";
            title = "Total: Nordea + Mandatum";
            days_to_show = 30;
            mandatum_entity = valueEntity;
          }
        ];
      }
    ];
  };
in
{
  systemd.services.home-assistant.preStart = lib.mkAfter ''
    ${pkgs.coreutils}/bin/install -Dm644 ${graphModule} ${
      lib.escapeShellArg "${config.services.home-assistant.configDir}/www/investments-history-graph.js"
    }
  '';

  services.home-assistant.config = {
    history = {};
    frontend.extra_module_url = [ "/local/investments-history-graph.js?v=${graphVersion}" ];

    input_number.${balanceKey} = {
      name = "Mandatum Bonus 80 starting balance";
      unit_of_measurement = "EUR";
      mode = "box";
      min = 0;
      max = 100000000;
      step = 0.01;
    };

    rest = [
      {
        resource = "https://www.mandatum.fi/globalassets/investmentgraphs/zzml00000148_js.json";
        scan_interval = 86400;
        sensor = [
          {
            name = "Mandatum Bonus 80 Quote";
            unique_id = "mandatum_bonus_80_quote";
            # Keep the latest and starting prices together so each estimate uses one poll.
            value_template = ''
              {# Mandatum can prefix the JSON with a UTF-8 byte order mark. #}
              {%- set prices = value_json if value_json is defined else value.lstrip('\ufeff') | from_json(none) -%}
              {%- if prices is sequence and prices is not string and prices is not mapping and prices -%}
                {%- set latest = prices[-1] -%}
                {%- if latest is sequence and latest | length == 2
                      and latest[0] is number and latest[1] is number and latest[1] > 0 -%}
                  {%- set baseline_timestamp = as_timestamp('${baselineDate}T00:00:00+00:00') * 1000 -%}
                  {%- set baseline = prices | selectattr(0, 'eq', baseline_timestamp) | first
                                      | default([none, none]) -%}
                  {%- set date = ((latest[0] / 1000) | timestamp_utc)[:10] -%}
                  {{- {'date': date, 'price': latest[1], 'baseline_price': baseline[1] | float(0)} | to_json -}}
                {%- endif -%}
              {%- endif -%}
            '';
          }
        ];
      }
    ];

    template = [
      {
        triggers = [
          { trigger = "state"; entity_id = feedEntity; }
          { trigger = "homeassistant"; event = "start"; }
        ];
        conditions = [
          {
            condition = "template";
            value_template = ''
              ${readFeed}
              ${readQuote}
              {{ feed.get('baseline_price', 0) > 0 and feed.date >= quote.get('date', "") }}
            '';
          }
        ];
        sensor = [
          {
            name = "Mandatum Bonus 80 last quote";
            unique_id = "mandatum_bonus_80_last_quote";
            default_entity_id = quoteEntity;
            device_class = "date";
            # Trigger-based template sensors restore their previous state after a restart.
            state = ''
              ${readFeed}
              {{ feed.get('date') }}
            '';
            attributes.quote = "{{ states('${feedEntity}') | from_json({}) }}";
          }
        ];
      }
      {
        sensor = [
          {
            name = "Mandatum Bonus 80 valuation date";
            unique_id = "mandatum_bonus_80_valuation_date";
            default_entity_id = dateEntity;
            device_class = "date";
            state = ''
              ${readFeed}
              ${readQuote}
              {{ quote.get('date', feed.get('date')) }}
            '';
          }
          {
            name = "Mandatum Bonus 80 estimated value";
            unique_id = "mandatum_bonus_80_estimated_value";
            default_entity_id = valueEntity;
            unit_of_measurement = "EUR";
            device_class = "monetary";
            state_class = "total";
            state = ''
              ${readQuote}
              {% set balance = states('${balanceEntity}') | float(0) %}
              {% set baseline = quote.get('baseline_price', 0) %}
              {{ (balance * quote.price / baseline) | round(2) if balance > 0 and baseline > 0 else none }}
            '';
          }
        ];
      }
    ];

    lovelace.dashboards.investments-dashboard = {
      mode = "yaml";
      title = "Investments";
      icon = "mdi:finance";
      show_in_sidebar = true;
      filename = "${investmentsDashboard}";
    };
  };
}
