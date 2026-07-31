<div align="center">
  <img src="[local asset]
</div>

# DataDonor

DataDonor is an iOS application designed to run in the background, collect all available Apple Health data via HealthKit, and securely transmit it to a local Linux server. The app features mDNS server discovery, strict Wi-Fi SSID network monitoring, and automatic background syncs to ensure your health data remains securely stored on your own local infrastructure.

## Features
- **HealthKit Integration**: Requests authorization and collects time-series data across all available HealthKit identifiers.
- **mDNS Server Discovery**: Automatically finds your local backend server via Bonjour (`_datadonor._tcp`) without manual IP configuration.
- **Background URLSession**: Ensures that massive historical data payloads successfully upload even if the app is placed in the background.
- **Network Path Monitoring**: Restricts data syncing to a specific Wi-Fi SSID to ensure data only transfers when connected to your secure local network.
- **Self-Signed Certificate Trust**: Allows the use of locally signed certificates for your Linux server backend.

## Server Specification
This app requires a backend server to receive the data. See the `server_specification.md` document for the full JSON payload specifications, checkpoint syncing mechanics, and endpoint requirements.

## Author
DataDonor contributors (<noreply@example.com>)

## Repository
[https://github.com/example/datadonor](https://github.com/example/datadonor)

## License
Functional Source License, Version 1.1, MIT Future License (`FSL-1.1-MIT`). Copyright 2026 Tom Sella.
