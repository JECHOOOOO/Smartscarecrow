import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../services/pi_wifi_open.dart'
    if (dart.library.js_interop) '../services/pi_wifi_open_web.dart';

const piWifiUrl = 'http://10.42.27.1:8787/';

class PiWifiButton extends StatelessWidget {
  const PiWifiButton({super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.wifi_rounded, size: 20),
    label: const Text('Pi Wi-Fi'),
    onPressed: () => Navigator.push(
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
  final pin = TextEditingController();
  String code = '', note = '', current = '', ip = '';
  bool enabled = true,
      pending = false,
      joining = false,
      offline = false,
      editing = false;
  List<Map<String, dynamic>> networks = [];
  Timer? timer;
  @override
  void dispose() {
    timer?.cancel();
    pin.dispose();
    super.dispose();
  }

  Future<void> request(
    String action, [
    Map<String, dynamic> args = const {},
  ]) async {
    if (pending) return;
    final secret = code.isEmpty ? pin.text : code;
    setState(() {
      pending = true;
      offline = false;
      if (action != 'status') note = '';
    });
    try {
      final response = await http
          .post(
            Uri.parse('$piWifiUrl$action'),
            headers: {
              'Content-Type': 'application/json',
              if (!kIsWeb) 'Origin': 'http://10.42.27.1:8787',
            },
            body: jsonEncode({'code': secret, ...args}),
          )
          .timeout(const Duration(seconds: 16));
      if (!mounted) return;
      final d = jsonDecode(utf8.decode(response.bodyBytes));
      if (response.statusCode >= 400) {
        if (response.statusCode == 401) code = '';
        note = d['error'] ?? 'Unable to access Pi Wi-Fi.';
        return;
      }
      code = secret;
      pin.clear();
      note = d['message'] ?? '';
      joining = response.statusCode == 202 || (joining && d['busy'] == true);
      if (d['networks'] != null) {
        current = d['name'];
        ip = d['ip'];
        enabled = d['enabled'] ?? true;
        networks = List<Map<String, dynamic>>.from(d['networks']);
        networks.sort((a, b) => (b['signal'] as int).compareTo(a['signal']));
      }
    } catch (_) {
      if (mounted) {
        offline = true;
        note =
            'Join SmartScarecrow and allow local network access. If your browser blocks it, use offline setup.';
      }
    } finally {
      if (mounted) {
        setState(() => pending = false);
        timer?.cancel();
        if (code.isNotEmpty && enabled && !editing) {
          timer = Timer(Duration(seconds: joining ? 4 : 35), () {
            if (mounted &&
                ModalRoute.of(context)?.isCurrent == true &&
                WidgetsBinding.instance.lifecycleState ==
                    AppLifecycleState.resumed)
              request(joining ? 'status' : 'scan');
          });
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
        ? 'Connected · $ip'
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
      enabled: allowed || connected,
      onTap: connected || !allowed || joining || pending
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
    final unlocked = code.isNotEmpty;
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
          if (unlocked && enabled)
            IconButton(
              tooltip: 'Scan again',
              onPressed: pending || joining ? null : () => request('scan'),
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
                if (pending || joining)
                  const LinearProgressIndicator(minHeight: 2),
                if (!unlocked)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Connect to the SmartScarecrow hotspot to view nearby networks.',
                        ),
                        const SizedBox(height: 18),
                        TextField(
                          controller: pin,
                          obscureText: true,
                          keyboardType: TextInputType.number,
                          maxLength: 8,
                          decoration: const InputDecoration(
                            labelText: 'Pi setup code',
                            prefixIcon: Icon(Icons.lock_outline),
                          ),
                          onSubmitted: (_) => request('scan'),
                        ),
                        FilledButton(
                          onPressed: pending ? null : () => request('scan'),
                          child: Text(pending ? 'Scanning…' : 'View networks'),
                        ),
                      ],
                    ),
                  ),
                if (unlocked)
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
                if (offline) ...[
                  TextButton(
                    onPressed: () => openPiWifi(piWifiUrl),
                    child: const Text('Open offline setup'),
                  ),
                  const Center(child: SelectableText(piWifiUrl)),
                ],
                if (unlocked && enabled) ...[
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
