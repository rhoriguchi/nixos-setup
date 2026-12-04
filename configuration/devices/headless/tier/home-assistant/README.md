# Home Assistant

## Login

<https://home-assistant.00a.ch/auth/oidc/redirect>

## Setup

- Add integrations
  - AirGradient
    - Host: `esp32c3-0259c0.local`
      Rename: `AirGradient ONE`
  - Discord
    - Get `API Token` from <https://discord.com/developers/applications> for `Home Assistant bot`
  - Homekit Device
    - `DIRIGERA (Bridge)`
  - Govee lights local
    - Serial number: `C6:39:C8:35:34:31:6F:67`
      Rename: `light.bedroom_nightstand_lamp_left`
    - Serial number: `08:D5:D1:35:34:37:5C:1A`
      Rename: `light.bedroom_nightstand_lamp_right`
    - Serial number: `7E:2A:E6:4F:9A:7C:17:A7`
      Rename: `light.office_monitor_light_bar`
  - Philips Hue
    - Host: `C42996CAC1E6.local`
  - Shelly
    - Wake up sensor with button or wait till it shows up
  - Thread
  - Withings
    - Name: `Home Assistant`
  - UI eXtension
- Settings to change
  - `Profile` (bottom left user icon) -> `Advanced mode = true`
  - Configure default network interface
    - `Settings` -> `System` -> `Network` -> `Network adapter`
  - Setup automatic backups
    - `Settings` -> `System` -> `Backups` -> `Set up backups`
    - `Settings` -> `System` -> `Backups` -> `Configure backup settings` -> `Locations` -> `This system` -> `[COG ICON]` -> `Encryption` -> `Turn off`
  - Add guest user
    - `Settings` -> `People` -> `Add person`
      - Name: `Guest`
      - Allow login: `true`
        - Password: `RANDOM_PASSWORD`
        - Local Access only: `true`
        - Administrator: `false`
    - Get ID from <https://home-assistant.00a.ch/config/users> and update `trusted_users` in [auth.nix](./auth.nix)
  - Set default dashboard
    - `Settings` -> `Dashboards` -> `Overview (User created)` ->  `[KEBAB MENU ICON]` -> `Set as default`
  - Delete all areas
    - `Settings` -> `Areas & zones` -> `Areas`

## Configure Shelly devices

Configure:

- `shellyhtg3-34b7da8ccedc`
- `shellyhtg3-84fce639c104`
- `shellyhtg3-e4b3232ff0fc`
- `shellyhtg3-e4b323327c90`
- `shellyhtg3-e4b323327cf4`

1. Open in browser:`http://HOSTNAME.local/#/settings/web-socket`
2. Outbound websocket settings
   - Enable: `true`
   - Connection type: `TLS no validation`:
   - Server: `wss://home-assistant.00a.ch/api/shelly/ws`
