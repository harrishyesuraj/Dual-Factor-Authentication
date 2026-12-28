// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Help & Instructions')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          _Section(
            title: 'First-time setup',
            items: [
              'Find your backend PC IP address (e.g. 172.22.34.182).',
              'Enter the Backend URL in Settings, e.g. '
                  'http://172.22.34.182:8000.',
              'Set Device ID to ESP32_001 (or your reader id).',
              'Tap "Test connection" then "Save".',
            ],
          ),
          _Section(
            title: 'Connecting the ESP32 RC522 reader',
            items: [
              'Power the ESP32 and wait for heartbeat.',
              'Verify the device shows as online in the admin Devices list.',
              'Keep the reader and backend on the same network.',
            ],
          ),
          _Section(
            title: 'Enrolling users & scanning RFID cards',
            items: [
              'Open Admin -> Users -> pick a user -> Enroll face.',
              'Use "Scan card" to read the UID from the reader (preferred).',
              'Use "Type UID" only as a fallback.',
              'Confirm the card is not already registered to another user.',
            ],
          ),
          _Section(
            title: 'Dual-factor login flow',
            items: [
              '1. Face verification (camera).',
              '2. Tap RFID card on the reader.',
              '3. Relay unlocks on success.',
            ],
          ),
          _Section(
            title: 'Troubleshooting',
            items: [
              'Timeouts: check backend URL and network.',
              'Hotspot/USB tunnel: ensure both devices share the network.',
              'Camera flip: Advanced -> Show developer tools -> flip frames.',
              'Admin reset: disabled by default (ENABLE_ADMIN_RESET=false).',
            ],
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<String> items;
  const _Section({required this.title, required this.items});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('\u2022 '),
                    Expanded(child: Text(item)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
