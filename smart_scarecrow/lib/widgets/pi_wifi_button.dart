import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/pi_wifi_open.dart'
    if (dart.library.js_interop) '../services/pi_wifi_open_web.dart';

const piWifiUrl = 'http://10.42.27.1:8787/';

class PiWifiButton extends StatelessWidget {
  const PiWifiButton({super.key});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.wifi_rounded, size: 20),
    label: const Text('Pi Wi-Fi'),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Connect Pi to Wi-Fi'),
        content: const SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '1. Join SmartScarecrow in your phone or laptop Wi-Fi settings. Stay connected even if it says “No internet”.',
              ),
              SizedBox(height: 14),
              Text(
                '2. Open the local setup page. Enter your setup code and select a nearby 2.4 GHz network.',
              ),
              SizedBox(height: 14),
              SelectableText(
                piWifiUrl,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 8),
              Text('Bookmark this address for offline access.'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(const ClipboardData(text: piWifiUrl));
              if (context.mounted)
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Setup address copied')),
                );
            },
            child: const Text('Copy address'),
          ),
          FilledButton(
            onPressed: () async {
              if (!await openPiWifi(piWifiUrl) && context.mounted) {
                await Clipboard.setData(const ClipboardData(text: piWifiUrl));
                if (context.mounted)
                  showDialog<void>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('Setup address copied'),
                      content: const Text(
                        'Paste it into your browser while connected to SmartScarecrow.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('OK'),
                        ),
                      ],
                    ),
                  );
              }
            },
            child: const Text('Open Wi-Fi setup'),
          ),
        ],
      ),
    ),
  );
}
