{ config, lib, ... }:
let
  # ewz.econatur 2027 (Privatkund*innen NNA <= 60'000 kWh, Stadt Zürich)
  # Excl. MwSt: Hochtarif 25.85 Rp./kWh (Mon-Sat 06:00-22:00), Niedertarif 15.15 Rp./kWh (other times).
  # Incl. 8.1% Swiss MwSt:
  peakPrice = "0.2794385";
  offpeakPrice = "0.1637715";
  isPeakExpr = "now().weekday() < 6 and 6 <= now().hour < 22";
  meterIds = [
    "server_power_energy_daily"
    "server_power_energy_monthly"
    "server_power_energy_yearly"
    "server_power_energy_total"
  ];
  costTemplate = period: ''
    {% set p = states('sensor.server_power_energy_${period}_peak') | float(0) %}
    {% set o = states('sensor.server_power_energy_${period}_offpeak') | float(0) %}
    {{ (p * ${peakPrice} + o * ${offpeakPrice}) | round(2) }}
  '';
  energyTemplate = period: ''
    {% set p = states('sensor.server_power_energy_${period}_peak') | float(0) %}
    {% set o = states('sensor.server_power_energy_${period}_offpeak') | float(0) %}
    {{ (p + o) | round(3) }}
  '';
  costAvailability = period: ''
    {{ is_number(states('sensor.server_power_energy_${period}_peak')) or is_number(states('sensor.server_power_energy_${period}_offpeak')) }}
  '';
in
{
  config = lib.mkIf config.host.home-assistant.enable {
    services.home-assistant = {
      extraComponents = [ "utility_meter" ];
      config = {
        utility_meter = {
          server_power_energy_daily = {
            name = "Server Power Energy Daily";
            source = "sensor.server_power_energy";
            cycle = "daily";
            tariffs = [
              "peak"
              "offpeak"
            ];
          };
          server_power_energy_monthly = {
            name = "Server Power Energy Monthly";
            source = "sensor.server_power_energy";
            cycle = "monthly";
            tariffs = [
              "peak"
              "offpeak"
            ];
          };
          server_power_energy_yearly = {
            name = "Server Power Energy Yearly";
            source = "sensor.server_power_energy";
            cycle = "yearly";
            tariffs = [
              "peak"
              "offpeak"
            ];
          };
          server_power_energy_total = {
            name = "Server Power Energy Total";
            source = "sensor.server_power_energy";
            tariffs = [
              "peak"
              "offpeak"
            ];
          };
        };

        "automation server_power" = [
          {
            id = "server_power_tariff_switch";
            alias = "Server Power: switch ewz.econatur tariff";
            triggers = [
              {
                trigger = "time";
                at = [
                  "00:00:00"
                  "06:00:00"
                  "22:00:00"
                ];
              }
              {
                trigger = "homeassistant";
                event = "start";
              }
            ];
            actions = [
              {
                action = "select.select_option";
                target.entity_id = map (id: "select.${id}") meterIds;
                data.option = "{{ 'peak' if (${isPeakExpr}) else 'offpeak' }}";
              }
            ];
          }
        ];

        "template server_power" = [
          {
            sensor = [
              {
                name = "ewz.econatur tariff";
                unique_id = "ewz_econatur_tariff";
                default_entity_id = "sensor.ewz_econatur_tariff";
                icon = "mdi:clock-outline";
                state = "{{ 'peak' if (${isPeakExpr}) else 'offpeak' }}";
                attributes = {
                  label = "{{ 'Hochtarif (Peak)' if (${isPeakExpr}) else 'Niedertarif (Off-Peak)' }}";
                  schedule = "Mon-Sat 06:00-22:00 peak, other times off-peak";
                };
              }
              {
                name = "ewz.econatur electricity price";
                unique_id = "ewz_econatur_price";
                default_entity_id = "sensor.ewz_econatur_price";
                unit_of_measurement = "CHF/kWh";
                state_class = "measurement";
                icon = "mdi:currency-usd";
                state = "{{ (${peakPrice} if (${isPeakExpr}) else ${offpeakPrice}) | round(4) }}";
                attributes = {
                  plan = "ewz.econatur 2027 (NNA, Stadt Zürich)";
                  vat_percent = 8.1;
                  peak_chf_per_kwh_incl_vat = 0.2794;
                  offpeak_chf_per_kwh_incl_vat = 0.1638;
                  peak_chf_per_kwh_excl_vat = 0.2585;
                  offpeak_chf_per_kwh_excl_vat = 0.1515;
                };
              }
              {
                name = "Server Power cost rate";
                unique_id = "server_power_cost_rate";
                default_entity_id = "sensor.server_power_cost_rate";
                unit_of_measurement = "CHF/h";
                state_class = "measurement";
                icon = "mdi:cash-clock";
                availability = "{{ is_number(states('sensor.server_power_power')) and is_number(states('sensor.ewz_econatur_price')) }}";
                state = "{{ ((states('sensor.server_power_power') | float(0) / 1000) * (states('sensor.ewz_econatur_price') | float(0))) | round(4) }}";
              }
              {
                name = "Server Power Energy Daily";
                unique_id = "server_power_energy_daily_combined";
                default_entity_id = "sensor.server_power_energy_daily";
                unit_of_measurement = "kWh";
                device_class = "energy";
                state_class = "total_increasing";
                availability = costAvailability "daily";
                state = energyTemplate "daily";
              }
              {
                name = "Server Power Energy Monthly";
                unique_id = "server_power_energy_monthly_combined";
                default_entity_id = "sensor.server_power_energy_monthly";
                unit_of_measurement = "kWh";
                device_class = "energy";
                state_class = "total_increasing";
                availability = costAvailability "monthly";
                state = energyTemplate "monthly";
              }
              {
                name = "Server Power Energy Yearly";
                unique_id = "server_power_energy_yearly_combined";
                default_entity_id = "sensor.server_power_energy_yearly";
                unit_of_measurement = "kWh";
                device_class = "energy";
                state_class = "total_increasing";
                availability = costAvailability "yearly";
                state = energyTemplate "yearly";
              }
              {
                name = "Server Power Cost Daily";
                unique_id = "server_power_cost_daily";
                default_entity_id = "sensor.server_power_cost_daily";
                unit_of_measurement = "CHF";
                device_class = "monetary";
                state_class = "total";
                availability = costAvailability "daily";
                state = costTemplate "daily";
              }
              {
                name = "Server Power Cost Monthly";
                unique_id = "server_power_cost_monthly";
                default_entity_id = "sensor.server_power_cost_monthly";
                unit_of_measurement = "CHF";
                device_class = "monetary";
                state_class = "total";
                availability = costAvailability "monthly";
                state = costTemplate "monthly";
              }
              {
                name = "Server Power Cost Yearly";
                unique_id = "server_power_cost_yearly";
                default_entity_id = "sensor.server_power_cost_yearly";
                unit_of_measurement = "CHF";
                device_class = "monetary";
                state_class = "total";
                availability = costAvailability "yearly";
                state = costTemplate "yearly";
              }
              {
                name = "Server Power Cost Total";
                unique_id = "server_power_cost_total";
                default_entity_id = "sensor.server_power_cost_total";
                unit_of_measurement = "CHF";
                device_class = "monetary";
                state_class = "total";
                availability = costAvailability "total";
                state = costTemplate "total";
              }
              {
                name = "Server Power Off-Peak Share Monthly";
                unique_id = "server_power_offpeak_share_monthly";
                default_entity_id = "sensor.server_power_offpeak_share_monthly";
                unit_of_measurement = "%";
                state_class = "measurement";
                icon = "mdi:weather-night";
                availability = costAvailability "monthly";
                state = ''
                  {% set p = states('sensor.server_power_energy_monthly_peak') | float(0) %}
                  {% set o = states('sensor.server_power_energy_monthly_offpeak') | float(0) %}
                  {% set total = p + o %}
                  {{ ((o / total) * 100) | round(1) if total > 0 else 0 }}
                '';
              }
            ];
          }
        ];
      };
    };
  };
}
