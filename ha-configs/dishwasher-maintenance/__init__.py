"""Assign the dishwasher maintenance sensor to its configured area."""

import logging

import probatio

from homeassistant.const import CONF_UNIQUE_ID
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers import area_registry, config_validation, entity_registry
from homeassistant.helpers.start import async_at_started
from homeassistant.helpers.typing import ConfigType

DOMAIN = "dishwasher_maintenance"
CONF_AREA = "area"
_LOGGER = logging.getLogger(__name__)

CONFIG_SCHEMA = probatio.Schema(
    {
        DOMAIN: {
            probatio.Required(CONF_AREA): config_validation.string,
            probatio.Required(CONF_UNIQUE_ID): config_validation.string,
        }
    },
    extra=probatio.ALLOW_EXTRA,
)


async def async_setup(hass: HomeAssistant, config: ConfigType) -> bool:
    """Assign the area after Home Assistant registers template entities."""
    area_name = config[DOMAIN][CONF_AREA]
    unique_id = config[DOMAIN][CONF_UNIQUE_ID]

    @callback
    def assign_area(hass: HomeAssistant) -> None:
        entities = entity_registry.async_get(hass)
        entity_id = entities.async_get_entity_id("binary_sensor", "template", unique_id)
        if entity_id is None:
            _LOGGER.error("Could not find dishwasher maintenance sensor %s", unique_id)
            return

        area = area_registry.async_get(hass).async_get_or_create(area_name)
        entities.async_update_entity(entity_id, area_id=area.id)

    async_at_started(hass, assign_area)
    return True
