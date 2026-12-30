import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../services/live_analysis_service.dart';
import '../services/pi_wifi_open.dart'
    if (dart.library.js_interop) '../services/pi_wifi_open_web.dart';

const piWifiUrl = 'http://10.42.27.1:8787/';

class PiWifiButton extends StatelessWidget {
  const PiWifiButton({super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.wifi_rounded, size: 20),
    label: const Text('Pi Wi-Fi'),
    onPressed: () => kIsWeb ? openHotspotPage('/pi-bluetooth.html') : Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const _WifiPage()),
    ),
  );
}

class _WifiPage extends StatefulWidget {
  const _WifiPage();
  @override
  State<_WifiPage> createState() => _WifiState();
}

class _WifiState extends State<_WifiPage> {
  final peer = WifiPeer();
  bool local = false;
  bool loaded = false;
  bool? hotspot;
  DateTime? verifyingUntil;
  String note = '', current = '', ip = '';
  bool enabled = true,
      pending = false,
      joining = false,
      offline = false,
      editing = false;
  List<Map<String, dynamic>> networks = [];
  Timer? timer;
  @override
  void initState() {
    super.initState();
    request('scan');
  }

  @override
  void dispose() {
    timer?.cancel();
    peer.close();
    super.dispose();
  }

  Future<Map<String, dynamic>> localCall(
    String action,
    Map<String, dynamic> args,
  ) async {
    final response = await http
        .post(
          Uri.parse('$piWifiUrl$action'),
          headers: {
            'Content-Type': 'application/json',
            if (!kIsWeb) 'Origin': 'http://10.42.27.1:8787',
          },
          body: utf8.encode(jsonEncode(args)),
        )
        .timeout(Duration(seconds: action == 'status' ? 2 : 16));
    final data =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    if (!data.containsKey('networks') &&
        !data.containsKey('error') &&
        data['accepted'] != true) {
      throw StateError('Not the Pi');
    }
    return data;
  }

  Future<Map<String, dynamic>> send(
    String action,
    Map<String, dynamic> args,
  ) async {
    // Never replay a state-changing request when the connection drops.
    if (action != 'scan' && action != 'status') {
      return local ? localCall(action, args) : peer.call(action, args);
    }
    if (kIsWeb && !local && (!peer.connected || action == 'scan')) {
      // Probe only with a read. A local route survives an uplink change.
      try {
        final status = await localCall('status', {});
        if (status['networks'] is List) {
          local = true;
          peer.close();
          if (action == 'status') return status;
        }
      } catch (_) {
        // The browser may block access to a private HTTP address.
      }
      if (!mounted || (!local && !peer.connected && !peer.available)) {
        throw StateError('No route');
      }
    }
    if (!kIsWeb && !local && !peer.connected) {
      if (liveAnalysisService.isConnected) {
        local = true;
      } else {
        try {
          await localCall('status', {});
          local = true;
        } catch (_) {
          if (!mounted || !peer.available) rethrow;
        }
      }
    }
    if (!local && (peer.connected || peer.available)) {
      try {
        final data = await peer.call(action, args);
        local = false;
        return data;
      } catch (_) {
        if (!mounted || kIsWeb) rethrow;
      }
    }
    try {
      if (!local) await localCall('status', {});
      local = true;
      return await localCall(action, args);
    } catch (_) {
      final wasLocal = local;
      local = false;
      if (wasLocal && mounted && peer.available) return peer.call(action, args);
      rethrow;
    }
  }

  Future<void> disconnect() async {
    editing = true;
    timer?.cancel();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Disconnect from $current?'),
        content: Text(
          local
              ? 'Only the router connection will be disconnected. Keep your device on SmartScarecrow.'
              : 'This will end remote access. To switch directly, cancel and tap another network. To reconnect later, use the SmartScarecrow hotspot.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    editing = false;
    if (!mounted) return;
    if (ok == true) {
      await request('disconnect');
    } else {
      await request('status');
    }
  }

  Future<void> request(
    String action, [
    Map<String, dynamic> args = const {},
  ]) async {
    if (pending) return;
    setState(() {
      pending = true;
      offline = false;
      if (action != 'status') note = '';
    });
    try {
      final d = await send(action, args);
      if (!mounted) return;
      if (d['error'] != null) {
        note = d['error'] ?? 'Unable to access Pi Wi-Fi.';
        return;
      }
      note = d['message'] ?? '';
      if (d['accepted'] == true) {
        verifyingUntil = DateTime.now().add(const Duration(seconds: 75));
        if (!local) peer.close();
      }
      joining = d['accepted'] == true || d['busy'] == true;
      if (!joining) verifyingUntil = null;
      if (d['networks'] != null) {
        loaded = true;
        hotspot = d['hotspot'] as bool?;
        current = d['name'];
        ip = d['ip'];
        enabled = d['enabled'] ?? true;
        networks = List<Map<String, dynamic>>.from(d['networks']);
        networks.sort((a, b) => (b['signal'] as int).compareTo(a['signal']));
      }
    } catch (error) {
      if (mounted) {
        offline = true;
        joining = verifyingUntil?.isAfter(DateTime.now()) == true;
        note = error is UnsupportedError
            ? 'Sign in with the Pi owner account for remote access.'
            : joining
            ? 'Waiting for the Pi to reconnect. The change is not yet verified.'
            : 'Pi unreachable. Check Pi power and Wi-Fi. For local control, connect this device to SmartScarecrow and scan again.';
      }
    } finally {
      if (mounted) {
        setState(() => pending = false);
        timer?.cancel();
        if ((enabled || offline || !loaded) && !editing) {
          timer = Timer(
            Duration(
              seconds: joining
                  ? 4
                  : offline
                  ? 10
                  : 35,
            ),
            () {
              if (mounted &&
                  !editing &&
                  ModalRoute.of(context)?.isCurrent == true)
                request(joining ? 'status' : 'scan');
            },
          );
        }
      }
    }
  }

  Future<void> choose(Map<String, dynamic> n) async {
    if (pending || joining) return;
    editing = true;
    timer?.cancel();
    String password = '';
    bool hidden = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(n['name']),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("WPA2 · 2.4 GHz · ${n['signal']}%"),
                const SizedBox(height: 16),
                TextField(
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  obscureText: hidden,
                  onChanged: (v) => password = v,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    helperText: n['saved'] == true
                        ? 'Leave blank to reuse saved password'
                        : null,
                    helperMaxLines: 2,
                    suffixIcon: IconButton(
                      tooltip: 'Show or hide password',
                      icon: Icon(
                        hidden
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () => update(() => hidden = !hidden),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Connect'),
            ),
          ],
        ),
      ),
    );
    editing = false;
    if (!mounted) return;
    if (ok == true) {
      await request('join', {'key': n['key'], 'password': password});
    } else {
      await request('status');
    }
  }

  Widget row(Map<String, dynamic> n, {bool connected = false}) {
    final missing = n['missing'] == true;
    final int signal = n['signal'];
    final allowed = n['available'] == true;
    final detail = connected
        ? (offline ? 'Last connected' : 'Connected · $ip')
        : missing
        ? 'Saved · Not in range'
        : [
            if (n['saved'] == true) 'Saved',
            n['security'],
            n['band'] == true ? '2.4 GHz' : '5 GHz only',
            if (!allowed) 'Unsupported',
          ].join(' · ');
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 3),
      title: Text(
        n['name'],
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w500,
          color: connected ? Colors.teal.shade800 : null,
        ),
      ),
      subtitle: Text(detail),
      trailing: missing
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (n['security'] != 'Open')
                  const Icon(Icons.lock_outline, size: 16),
                const SizedBox(width: 6),
                Icon(
                  signal >= 75
                      ? Icons.signal_wifi_4_bar
                      : signal >= 50
                      ? Icons.network_wifi_3_bar
                      : signal >= 25
                      ? Icons.network_wifi_2_bar
                      : Icons.network_wifi_1_bar,
                  semanticLabel: '$signal percent',
                  color: connected ? Colors.teal.shade700 : null,
                ),
              ],
            ),
      enabled: !offline && (allowed || connected),
      onTap: offline || connected || !allowed || joining || pending
          ? null
          : () => choose(n),
    );
  }

  Widget section(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
    child: Text(
      title,
      style: TextStyle(
        color: Colors.teal.shade800,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final nearby = networks.where(
      (n) => n['missing'] != true && n['name'] != current,
    );
    final saved = networks.where(
      (n) => n['missing'] == true && n['name'] != current,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pi Wi-Fi'),
        actions: [
          if (enabled || offline || !loaded)
            IconButton(
              tooltip: 'Scan again',
              onPressed: pending || (joining && !offline)
                  ? null
                  : () => request('scan'),
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                if (kIsWeb)
                  ListTile(
                    leading: const Icon(Icons.bluetooth),
                    title: const Text('Connect via Bluetooth'),
                    subtitle: const Text('Scan and change Wi-Fi even when the Pi is offline'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: joining ? null : () => openHotspotPage('/pi-bluetooth.html'),
                  ),
                if (pending || joining)
                  const LinearProgressIndicator(minHeight: 2),
                if (!loaded && pending)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('Scanning from the Pi…'),
                  ),
                if (loaded && !offline)
                  ListTile(
                    leading: Icon(local ? Icons.wifi : Icons.cloud_outlined),
                    title: Text(
                      local
                          ? 'Local · SmartScarecrow'
                          : 'Remote · Raspberry Pi',
                    ),
                    subtitle: Text(
                      hotspot == false
                          ? 'Hotspot unavailable'
                          : hotspot == true || local
                          ? 'SmartScarecrow hotspot active'
                          : 'Select a 2.4 GHz WPA2 network to switch directly.',
                    ),
                  ),
                if (loaded && !offline && (!enabled || (!kIsWeb && local)))
                  SwitchListTile(
                    title: const Text('Use Wi-Fi'),
                    subtitle: const Text('SmartScarecrow hotspot stays on'),
                    value: enabled,
                    onChanged: pending || joining
                        ? null
                        : (v) => request('toggle', {'enabled': v}),
                  ),
                if (note.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    child: Text(note),
                  ),
                if (offline && kIsWeb)
                  TextButton.icon(
                    icon: const Icon(Icons.wifi),
                    label: const Text('Pi Wi-Fi via hotspot'),
                    onPressed: () => openHotspotPage(piWifiUrl),
                  ),
                if (offline && loaded)
                  section('Last scan · reconnect to make changes'),
                if (loaded && enabled) ...[
                  if (current.isNotEmpty)
                    row(
                      networks.firstWhere(
                        (n) => n['name'] == current,
                        orElse: () => {
                          'name': current,
                          'security': 'WPA2',
                          'signal': 0,
                        },
                      ),
                      connected: true,
                    ),
                  if (current.isNotEmpty && !offline)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: TextButton.icon(
                          onPressed: pending || joining ? null : disconnect,
                          icon: const Icon(Icons.link_off),
                          label: const Text('Disconnect'),
                        ),
                      ),
                    ),
                  const Divider(height: 1),
                  section('Available networks'),
                  if (nearby.isEmpty)
                    const ListTile(title: Text('No other networks in range')),
                  for (final n in nearby) row(n),
                  if (saved.isNotEmpty) ...[
                    const Divider(),
                    section('Saved networks'),
                    for (final n in saved) row(n),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
