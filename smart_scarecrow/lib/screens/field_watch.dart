import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../models/crop_analysis.dart';
import '../models/treatment.dart';
import '../services/live_analysis_service.dart';
import '../services/cloud_firestore_service.dart';
import '../services/husky_labels.dart'
    if (dart.library.js_interop) '../services/husky_labels_web.dart';
import '../widgets/analysis_image.dart';
import '../widgets/live_camera_card.dart';
import '../widgets/pi_wifi_button.dart';
import '../widgets/treatment_days.dart';
import '../widgets/upload_analysis_button.dart';
import 'compact_monitoring_screen.dart';

const ink = Color(0xff112f26),
    green = Color(0xff106448),
    muted = Color(0xff526b61),
    mint = Color(0xffdef1e7),
    paper = Color(0xfff2f6f2),
    amber = Color(0xfffff0cc),
    gold = Color(0xff854600);
const gap = SizedBox(height: 12);
const bold = TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ink);
Widget note(String text) =>
    Text(text, style: const TextStyle(fontSize: 12, color: muted, height: 1.5));
Widget title(String t) => Text(
  t,
  style: const TextStyle(
    fontSize: 24,
    fontWeight: FontWeight.w800,
    letterSpacing: -.7,
    color: ink,
  ),
);
Widget box(Widget child) => Card(
  child: Padding(padding: const EdgeInsets.all(16), child: child),
);
Widget col(List<Widget> items) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  mainAxisSize: MainAxisSize.min,
  children: items,
);
Widget pill(String t, {bool pending = false}) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
  decoration: BoxDecoration(
    color: pending ? amber : mint,
    borderRadius: BorderRadius.circular(20),
  ),
  child: Text(
    t,
    style: TextStyle(
      color: pending ? gold : green,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    ),
  ),
);
String date(DateTime t) => t.toLocal().toString().split('.').first;
String area(String? a) =>
    [
      '',
      'unknown',
      'unassigned',
      'null',
      '-',
      'n/a',
      'none',
    ].contains(a?.trim().toLowerCase() ?? '')
    ? 'Area unassigned'
    : 'Area ${a!.trim()}';
bool suspect(CropAnalysis a) => a.classification == 'PEST_INFESTED';
String result(CropAnalysis a) => switch (a.classification) {
  'HEALTHY' => 'Healthy rice',
  'HARVESTING' => 'Ripening or harvest signs',
  'PEST_INFESTED' => 'Possible pest damage',
  _ => 'New photo needed',
};

class FieldWatch extends StatefulWidget {
  const FieldWatch({super.key, required this.owner});
  final String owner;
  @override
  State<FieldWatch> createState() => _FieldWatchState();
}

class _FieldWatchState extends State<FieldWatch> {
  final s = liveAnalysisService;
  int tab = 0;
  String? selected;
  bool onlyBirds = false, storageOk = true;
  Map<String, dynamic> reviews = {};
  List<Map<String, dynamic>> birds = [];
  Timer? alarm, clock;
  String? banner;
  String get storeKey => 'field-watch-v1-${widget.owner}';
  @override
  void initState() {
    super.initState();
    try {
      final saved = jsonDecode(loadLabel(storeKey) ?? '{}');
      reviews = Map<String, dynamic>.from(saved['reviews'] ?? {});
      birds = List<Map<String, dynamic>>.from(saved['birds'] ?? []);
    } catch (_) {
      storageOk = false;
    }
    s.addListener(update);
    update();
    clock = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    s.removeListener(update);
    alarm?.cancel();
    clock?.cancel();
    super.dispose();
  }

  void save() {
    storageOk = saveLabel(
      storeKey,
      jsonEncode({'reviews': reviews, 'birds': birds}),
    );
  }

  void update() {
    final t = s.telemetry;
    bool bird(dynamic ids) => ids is List && ids.contains(1);
    final raw = t.containsKey('bird_alert_at')
        ? t['bird_alert_at']
        : bird(t['huskylens_ids'])
        ? t['huskylens_readings_at']
        : bird(t['huskylens_last_ids'])
        ? t['huskylens_last_at']
        : null;
    final at = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    final now = DateTime.now();
    final last = birds.isEmpty ? null : DateTime.tryParse(birds.first['at']);
    if (at != null &&
        s.isEffectivelyConnected &&
        t['esp32_online'] != false &&
        t['huskylens_online'] == true &&
        t['huskylens_learned'] != 0 &&
        !at.isAfter(now.add(const Duration(seconds: 2))) &&
        (last == null || at.difference(last) >= const Duration(seconds: 15)) &&
        (t.containsKey('bird_alert_at') ||
            now.difference(at) < const Duration(seconds: 25))) {
      final zone = area(t['huskylens_zone']?.toString());
      birds.insert(0, {'at': at.toIso8601String(), 'area': zone});
      if (birds.length > 500) birds.removeLast();
      save();
      if (now.difference(at) < Duration(seconds: s.isConnected ? 6 : 25)) {
        banner = '${date(at).substring(11)} · $zone';
        alarm?.cancel();
        alarm = Timer(
          const Duration(seconds: 5),
          () => setState(() => banner = null),
        );
      }
    }
    if (mounted) setState(() {});
  }

  void go(int n, {String? id, bool birdsOnly = false}) => setState(() {
    tab = n;
    onlyBirds = birdsOnly;
    if (id != null) selected = id;
  });
  List<CropAnalysis> get records {
    final byId = <String, CropAnalysis>{};
    for (final a in [s.uploadResult, s.value, ...s.analysisHistory]) {
      if (a != null && a.isLive) byId.putIfAbsent(a.analysisId, () => a);
    }
    return byId.values.toList();
  }

  String status(CropAnalysis a) =>
      reviews[a.analysisId]?['status'] ?? 'Needs review';
  Treatment? treatment(CropAnalysis a) {
    final ev = s.sprayHistory
        .where((e) => e.analysisId == a.analysisId)
        .firstOrNull;
    final logged = DateTime.tryParse(reviews[a.analysisId]?['treated'] ?? '');
    if (ev != null) return Treatment(area: ev.area, sprayedAt: ev.completedAt);
    return logged == null
        ? null
        : Treatment(area: area(a.zone), sprayedAt: logged);
  }

  Widget header(bool wide) {
    final warnings = s.connectionAlerts
        .where((e) => e.requiresAttention)
        .length;
    const icons = [
      Icons.space_dashboard_outlined,
      Icons.shield_outlined,
      Icons.grass_rounded,
      Icons.history,
    ];
    const labels = ['Overview', 'Alerts', 'Crop health', 'History'];
    final nav = Row(
      mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max,
      children: List.generate(4, (i) {
        final icon = Badge.count(
          count: warnings,
          isLabelVisible: i == 1 && warnings > 0,
          child: Icon(icons[i], size: 18),
        );
        final text = Text(
          labels[i],
          style: TextStyle(
            fontSize: wide ? 14 : 11,
            fontWeight: FontWeight.w600,
          ),
        );
        final button = TextButton(
          onPressed: () => go(i),
          style: TextButton.styleFrom(
            backgroundColor: i == tab ? mint : null,
            foregroundColor: i == tab ? green : ink,
            padding: EdgeInsets.symmetric(
              horizontal: wide ? 13 : 1,
              vertical: 9,
            ),
          ),
          child: wide
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [icon, const SizedBox(width: 6), text],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [icon, const SizedBox(height: 4), text],
                ),
        );
        return wide ? button : Expanded(child: button);
      }),
    );
    return Material(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: col([
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: const Color(0xff103e30),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.grass,
                  color: Color(0xffd7f18d),
                  size: 22,
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(child: Text('Smart Scarecrow', style: bold)),
              if (wide) nav,
              if (wide) const Spacer(),
              const PiWifiButton(),
            ],
          ),
          if (!wide) nav,
        ]),
      ),
    );
  }

  Widget climate() {
    String read(String k, String u) {
      final v = s.telemetry[k];
      return s.hasDhtReading && v is num ? '${v.toStringAsFixed(1)}$u' : '—$u';
    }

    return Tooltip(
      message: s.hasDhtReading
          ? 'DHT22 · ${s.dhtTimestamp?.toLocal()}'
          : 'Waiting for fresh DHT22 readings',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.thermostat_rounded, color: Colors.orange, size: 23),
          Text(read('temperature', '°C'), style: bold),
          const SizedBox(width: 12),
          const Stack(
            alignment: Alignment.center,
            children: [
              Icon(Icons.water_drop, color: Color(0xff348ed5), size: 29),
              Padding(
                padding: EdgeInsets.only(top: 4),
                child: Icon(Icons.percent, size: 13, color: Colors.white),
              ),
            ],
          ),
          Text(read('humidity', '%'), style: bold),
        ],
      ),
    );
  }

  Widget upload() => UploadAnalysisButton(connected: s.isEffectivelyConnected);
  Widget thumbnail(CropAnalysis a) => ClipRRect(
    borderRadius: BorderRadius.circular(9),
    child: SizedBox(width: 64, height: 58, child: AnalysisImage(analysis: a)),
  );
  Widget summary(CropAnalysis? a) => box(
    col([
      if (s.uploadName != null)
        Row(
          children: [
            Expanded(
              child: Text(
                'Pinned upload · ${s.uploadName}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: s.showLatestReport,
              child: const Text('Show latest'),
            ),
          ],
        ),
      if (s.awaitingUpload) ...[
        const LinearProgressIndicator(),
        gap,
        note('Waiting for the Pi to analyze this upload…'),
      ] else if (a != null)
        Row(
          children: [
            thumbnail(a),
            const SizedBox(width: 12),
            Expanded(
              child: col([
                Text(result(a), style: bold),
                note('${date(a.capturedAt ?? a.analyzedAt)} · ${area(a.zone)}'),
                if (suspect(a)) note(status(a)),
              ]),
            ),
          ],
        )
      else
        note('Waiting for a crop report.'),
      gap,
      Wrap(
        spacing: 10,
        runSpacing: 6,
        children: [
          if (a != null && !s.awaitingUpload)
            OutlinedButton.icon(
              onPressed: () => go(2, id: a.analysisId),
              icon: const Icon(Icons.image_outlined),
              label: const Text('View image & analysis'),
            ),
          upload(),
        ],
      ),
    ]),
  );
  Widget progress(CropAnalysis a) {
    final tr = treatment(a);
    return col([
      if (tr != null) ...[
        note('${tr.area} · Started ${date(tr.sprayedAt)}'),
        Text(tr.status(DateTime.now()), style: bold),
        gap,
        TreatmentDays(treatment: tr, now: DateTime.now()),
      ] else
        note(
          'Awaiting a treatment record. The 7-day observation starts after application.',
        ),
    ]);
  }

  Widget overview(List<CropAnalysis> all) {
    final tracked = all.where(
      (a) => treatment(a) != null || status(a) == 'Confirmed',
    );
    return col([
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 6,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title('Field overview'),
              note(date(DateTime.now()).substring(0, 10)),
            ],
          ),
          climate(),
        ],
      ),
      gap,
      const LiveCameraCard(compact: true),
      gap,
      summary(all.firstOrNull),
      gap,
      box(
        col([
          Row(
            children: [
              const Expanded(child: Text('Treatment', style: bold)),
              TextButton.icon(
                onPressed: () => go(2),
                icon: const Icon(Icons.grass),
                label: const Text('Crop health'),
              ),
            ],
          ),
          if (tracked.isEmpty)
            note('No confirmed cases in the available reports.'),
          for (final a in tracked) ...[
            const Divider(),
            Row(
              children: [
                Expanded(child: Text('Report ${a.displayAnalysisId}')),
                TextButton(
                  onPressed: () => go(2, id: a.analysisId),
                  child: const Text('Open'),
                ),
              ],
            ),
            progress(a),
          ],
        ]),
      ),
    ]);
  }

  Widget alerts() {
    const old = CompactMonitoringScreen(tab: 1);
    final health = s.connectionAlerts.toList()
      ..sort(
        (a, b) => (b.requiresAttention ? 1 : 0) - (a.requiresAttention ? 1 : 0),
      );
    return col([
      title('Component alerts'),
      gap,
      box(
        col([
          Text(
            '${health.where((a) => a.requiresAttention).length} connection warnings',
            style: bold,
          ),
          note(
            'A lost signal can indicate a power or network issue. Check the device and its mounting point.',
          ),
          for (final h in health) old.healthTile(h),
        ]),
      ),
      gap,
      Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            onPressed: () => old.openServerUrlDialog(context),
            icon: const Icon(Icons.settings_ethernet),
            label: const Text('Pi server'),
          ),
          TextButton.icon(
            onPressed: s.refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh'),
          ),
          TextButton.icon(
            onPressed: () async {
              s.stopCloudSync();
              await cloudFirestoreService.signOut();
            },
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
        ],
      ),
    ]);
  }

  void review(CropAnalysis a, String value) {
    setState(() {
      reviews[a.analysisId] = {
        'status': value,
        'reviewed': DateTime.now().toIso8601String(),
      };
      save();
    });
  }

  Future<void> record(CropAnalysis a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Record completed treatment?'),
        content: Text(
          'Only confirm if treatment was applied just now for report ${a.displayAnalysisId}. This starts a 7-day observation in this browser. No sprayer command will be sent.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Record application'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true || treatment(a) != null) return;
    setState(() {
      reviews[a.analysisId]['treated'] = DateTime.now().toIso8601String();
      save();
    });
  }

  Widget report(CropAnalysis a) {
    final st = status(a);
    final tr = treatment(a);
    return box(
      col([
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 5,
          children: [
            Text('Report ${a.displayAnalysisId}', style: bold),
            if (suspect(a))
              pill(st, pending: st == 'Needs review' || st == 'Review later'),
          ],
        ),
        note('${area(a.zone)} · ${a.uploadId != null ? 'Upload' : a.source}'),
        gap,
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(
            color: paper,
            child: SizedBox(
              height: 242,
              child: AnalysisImage(analysis: a, fit: BoxFit.contain),
            ),
          ),
        ),
        gap,
        Text('AI assessment · ${result(a)}', style: bold),
        Text(a.reason),
        for (final v in a.visibleEvidence) note('• $v'),
        gap,
        if (a.capturedAt != null)
          note('${a.captureLabel} · ${date(a.capturedAt!)}'),
        note('Analyzed · ${date(a.analyzedAt)} · Confidence ${a.confidence}%'),
        if (suspect(a)) ...[
          const Divider(height: 30),
          if (tr == null && (st == 'Needs review' || st == 'Review later')) ...[
            const Text('Did you find pests in this area?', style: bold),
            note(
              'Check the affected plants. If unsure, keep this report for another look.',
            ),
            gap,
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                FilledButton(
                  onPressed: () => review(a, 'Confirmed'),
                  child: const Text('Confirm infestation'),
                ),
                OutlinedButton(
                  onPressed: () => review(a, 'No pests found'),
                  child: const Text('No pests found'),
                ),
                TextButton(
                  onPressed: st == 'Review later'
                      ? null
                      : () => review(a, 'Review later'),
                  child: const Text('Review later'),
                ),
              ],
            ),
          ] else if (tr == null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    st == 'Confirmed'
                        ? 'Infestation confirmed'
                        : 'No pests found',
                    style: bold,
                  ),
                ),
                TextButton(
                  onPressed: () => review(a, 'Needs review'),
                  child: const Text('Change'),
                ),
              ],
            ),
          if (st == 'Confirmed' || tr != null) ...[
            gap,
            const Text('Treatment', style: bold),
            gap,
            progress(a),
            if (tr == null) ...[
              gap,
              OutlinedButton(
                onPressed: () => record(a),
                child: const Text('Record treatment applied'),
              ),
            ],
          ],
          gap,
          note(
            'Field reviews and manual treatment records are saved in this browser only.',
          ),
        ],
      ]),
    );
  }

  Widget care(List<CropAnalysis> all) {
    final chosen =
        all.where((a) => a.analysisId == selected).firstOrNull ??
        all.firstOrNull;
    final pending = all
        .where(
          (a) =>
              suspect(a) &&
              ['Needs review', 'Review later'].contains(status(a)),
        )
        .length;
    return col([
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [title('Crop health'), upload()],
      ),
      note(
        '$pending awaiting review · ${all.where((a) => status(a) == 'Confirmed').length} confirmed',
      ),
      if (s.awaitingUpload) ...[
        gap,
        const LinearProgressIndicator(),
        note('Waiting for upload analysis…'),
      ],
      if (s.uploadResult != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => go(2, id: s.uploadResult!.analysisId),
            icon: const Icon(Icons.push_pin_outlined),
            label: const Text('My pinned upload'),
          ),
        ),
      gap,
      if (chosen == null)
        box(note('No reports available yet.'))
      else
        LayoutBuilder(
          builder: (context, c) {
            final side = c.maxWidth >= 760;
            final list = Card(
              clipBehavior: Clip.antiAlias,
              child: col([
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text('Field reports · ${all.length}', style: bold),
                ),
                SizedBox(
                  height: (all.length * 94.0).clamp(94.0, side ? 504.0 : 198.0),
                  child: ListView.builder(
                    primary: false,
                    itemCount: all.length,
                    itemBuilder: (ctx, i) {
                      final a = all[i];
                      return Material(
                        color: chosen.analysisId == a.analysisId
                            ? mint
                            : Colors.white,
                        child: InkWell(
                          onTap: () => go(2, id: a.analysisId),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                thumbnail(a),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: col([
                                    Text(
                                      result(a),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    note(date(a.capturedAt ?? a.analyzedAt)),
                                    note(
                                      '${a.displayAnalysisId} · ${area(a.zone)}',
                                    ),
                                    if (suspect(a))
                                      Text(
                                        status(a),
                                        style: const TextStyle(
                                          color: gold,
                                          fontSize: 12,
                                        ),
                                      ),
                                  ]),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ]),
            );
            return side
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 300, child: list),
                      const SizedBox(width: 14),
                      Expanded(child: report(chosen)),
                    ],
                  )
                : col([list, gap, report(chosen)]);
          },
        ),
    ]);
  }

  Widget history(List<CropAnalysis> all) {
    final events = <(DateTime, String, String, CropAnalysis?)>[
      for (final b in birds)
        (
          DateTime.parse(b['at']),
          'Bird detected',
          b['area'] + ' · HuskyLens',
          null,
        ),
      if (!onlyBirds)
        for (final a in all)
          (
            a.capturedAt ?? a.analyzedAt,
            result(a),
            '${a.captureClock == 'unverified' ? 'Time unverified · ' : ''}${area(a.zone)} · ${a.displayAnalysisId}',
            a,
          ),
      if (!onlyBirds)
        for (final a in all)
          if (treatment(a) != null)
            (
              treatment(a)!.sprayedAt,
              'Treatment recorded',
              a.displayAnalysisId,
              a,
            ),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    return col([
      title('History'),
      gap,
      Wrap(
        spacing: 8,
        children: [
          for (final choice in [false, true])
            ChoiceChip(
              label: Text(choice ? 'Birds' : 'All activity'),
              selected: onlyBirds == choice,
              onSelected: (_) => setState(() => onlyBirds = choice),
            ),
        ],
      ),
      gap,
      note(
        'Local time · Bird history includes the last 500 events received in this browser.',
      ),
      gap,
      if (events.isEmpty) box(note('No events yet.')),
      for (final e in events)
        Card(
          child: ListTile(
            leading: Icon(
              e.$4 == null ? Icons.flutter_dash : Icons.grass,
              color: green,
            ),
            title: Text(e.$2),
            subtitle: Text('${date(e.$1)} · ${e.$3}'),
            trailing: e.$4 == null ? null : const Icon(Icons.chevron_right),
            onTap: e.$4 == null ? null : () => go(2, id: e.$4!.analysisId),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final all = records;
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: green,
          surface: Colors.white,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          margin: EdgeInsets.zero,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xffdce6e0)),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: green,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
          ),
        ),
      ),
      child: Scaffold(
        backgroundColor: paper,
        body: SafeArea(
          child: Column(
            children: [
              header(width >= 980),
              if (!storageOk)
                const Text(
                  'Browser storage unavailable. Changes may only last this session.',
                ),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: SingleChildScrollView(
                        key: PageStorageKey('watch-$tab'),
                        padding: EdgeInsets.all(width < 600 ? 12 : 20),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1120),
                            child: switch (tab) {
                              0 => overview(all),
                              1 => alerts(),
                              2 => care(all),
                              _ => history(all),
                            },
                          ),
                        ),
                      ),
                    ),
                    if (banner != null)
                      Positioned(
                        top: 12,
                        left: 10,
                        right: 10,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 400),
                            child: Semantics(
                              liveRegion: true,
                              child: Material(
                                elevation: 4,
                                color: amber,
                                borderRadius: BorderRadius.circular(14),
                                child: ListTile(
                                  leading: const Icon(
                                    Icons.flutter_dash,
                                    color: gold,
                                  ),
                                  title: const Text(
                                    'Bird detected!',
                                    style: bold,
                                  ),
                                  subtitle: Text(banner!),
                                  trailing: TextButton(
                                    onPressed: () {
                                      banner = null;
                                      go(3, birdsOnly: true);
                                    },
                                    child: const Text('Log'),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
