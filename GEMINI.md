# GEMINI.md - PigeonPro Smart Loft App Context

## Project Overview
PigeonPro Smart Loft is a Flutter mobile application designed for pigeon fanciers to manage, monitor, and provision IoT hardware in their smart pigeon loft. It directly interfaces with the ESP8266 4-Channel Relay Control Portal (lights, exhaust fans, bath water pumps, trap doors) and monitors IP/CCTV video feeds.

### Core Technologies
- **Framework:** Flutter (Channel stable, Dart SDK `>=3.0.0 <4.0.0`)
- **Key Dependencies:**
  - `http`: REST API communication with the ESP8266 Web Server
  - `shared_preferences`: Persistent storage of device IP, credentials, and camera settings
  - `google_fonts`: Modern typography
  - `flutter_spinkit`: Loading & hardware state transition animations
  - `url_launcher`: Opening external feeds or documentation links
- **Architecture:** Service-Oriented Model-View Pattern

---

## Project Structure & Architecture

- **`lib/models/`**: Data models for IoT hardware state
  - `device_status.dart`: Represents relay states, Wi-Fi RSSI, uptime, and IP address.
  - `relay_channel.dart`: Per-relay model (id, custom label, active status).
- **`lib/services/`**: Integration and hardware communication services
  - `esp8266_service.dart`: HTTP REST client communicating with ESP8266 (`/status`, `/toggle`, `/relay`, `/all`, `/wifi`).
  - `cctv_service.dart`: Live loft camera stream handling and configuration (RTSP / MJPEG / HTTP).
  - `log_service.dart`: Local action logging and error telemetry.
- **`lib/screens/`**: UI Views
  - Main Dashboard (Relay toggle grid, loft temperature/status, quick actions).
  - Provisioning / Wi-Fi Setup Screen (Connect to `192.168.4.1` AP mode and configure router credentials).
  - Camera View Screen (Live loft video monitoring).
  - Settings Screen (Saved IP addresses, mDNS host, timeout configuration).
- **`lib/widgets/`**: Reusable UI components
  - Glassmorphic relay switch cards.
  - Connection status badge (Online, AP Mode, Reconnecting).

---

## ESP8266 Communication Protocol

The app discovers or connects to the ESP8266 module via three modes:
1. **mDNS Resolution:** Default target `http://relay.local`.
2. **Direct LAN IP:** User-configured static/DHCP IP (e.g., `http://192.168.1.150`).
3. **Provisioning AP Mode:** Direct connection to `http://192.168.4.1` when ESP8266 is in setup mode.

### API Contract
- `GET /status`: Polled periodically (every 2–3s) or on manual refresh to sync relay states.
- `GET /toggle?relay={1..4}`: Instant toggle without full reload.
- `GET /relay?id={1..4}&state={on|off}`: Explicit state enforcement.
- `GET /all?state={on|off}`: Master toggle all channels.
- `POST /wifi`: Body `ssid={ssid}&pass={password}` to commission device onto home Wi-Fi.

---

## Development Conventions

- **State Updates:** Ensure optimistic UI updates when toggling relays, rolling back if the HTTP request times out.
- **Network Resilience:** Handle socket exceptions and HTTP timeouts gracefully; show clear "Offline / AP Fallback" indicators.
- **Styling:** Follow the dark-mode aesthetic with teal/cyan accents consistent with PigeonPro's branding.

### Development Commands
```bash
flutter pub get
flutter run
flutter run -d chrome        # Quick web preview
flutter build apk --release  # Android production build
```
