# SanHeHuey · Boss

Personal iOS build on branch personal/boss-offline. Use the Boss iOS workflow and boss.yml. The original project.yml and old transport sources are retained for the other product and are excluded from this scheme. The application and packet tunnel have separate Boss bundle IDs. Re-sign both binaries using a profile with packet-tunnel-provider entitlement.

Export the working Boss profile in native .conf format from AmneziaWG. Select it once in the app, connect and accept the iOS VPN permission. Import only the original single-peer file for 31.59.74.116 on UDP 30015. Keys are never baked into the IPA or synced with a website. Keychain items stay on the device. The first launch of a newly imported profile must be from the app. A successful start also provisions the extension for launches from Settings.

The tunnel uses AmneziaWG 3.1 with MTU 1280. Country routing is based on registered destination prefixes, not language, domains or app identity. Both IP families have default routes. A local-only IPv6 address protects against direct IPv6 fallback when the profile lacks native IPv6. It cannot provide foreign IPv6 connectivity without server support. DNS follows the imported configuration. Direct destinations can see the real ISP address.

Routes/ru.txt is the concatenation of the IPv4 and IPv6 aggregated RU lists from https://github.com/ipverse/country-ip-blocks/tree/main/country/ru (CC0), with comments and blank lines removed. Updates require rebuilding. Run python3 Personal/check.py before release. The upstream Apple package revision and build commands are pinned in the workflow.

Device checks before use
- Import while the old VPN is off. Check the profile survives force quit and reconnect.
- Verify direct Russian egress and foreign VPN egress on both Wi-Fi and cellular, with the original website unavailable.
- Check switching networks, IPv6 and DNS. A connected system status alone is not proof of data transfer.
