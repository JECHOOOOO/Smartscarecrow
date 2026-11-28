import 'package:flutter/material.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool cropAlerts = true;
  bool systemAlerts = true;
  bool sensorAlerts = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: const Color(0xFFF7F9F5),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          const _ConnectionCard(),
          const SizedBox(height: 22),
          const Text(
            'Notifications',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.grass_rounded),
                  title: const Text('Crop analysis alerts'),
                  subtitle: const Text('Notify for pest or harvest findings'),
                  value: cropAlerts,
                  onChanged: (value) => setState(() => cropAlerts = value),
                ),
                const Divider(height: 1, indent: 58),
                SwitchListTile(
                  secondary: const Icon(Icons.memory_rounded),
                  title: const Text('System alerts'),
                  subtitle: const Text('Pi status and connection events'),
                  value: systemAlerts,
                  onChanged: (value) => setState(() => systemAlerts = value),
                ),
                const Divider(height: 1, indent: 58),
                SwitchListTile(
                  secondary: const Icon(Icons.sensors_rounded),
                  title: const Text('Sensor alerts'),
                  subtitle: const Text('Environmental threshold warnings'),
                  value: sensorAlerts,
                  onChanged: (value) => setState(() => sensorAlerts = value),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          const Text(
            'About',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          const Card(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.phone_android_rounded),
                  title: Text('App version'),
                  trailing: Text('1.0.0 prototype'),
                ),
                Divider(height: 1, indent: 58),
                ListTile(
                  leading: Icon(Icons.privacy_tip_outlined),
                  title: Text('Data mode'),
                  trailing: Text('Local only'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFE7F2EA),
        borderRadius: BorderRadius.circular(22),
      ),
      child: const Row(
        children: [
          Icon(Icons.cloud_off_rounded, color: Color(0xFF267A4B), size: 30),
          SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Live Raspberry Pi mode',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                SizedBox(height: 3),
                Text(
                  'Automatic updates from 192.168.1.41 every 5 seconds.',
                  style: TextStyle(color: Color(0xFF52675A), fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
