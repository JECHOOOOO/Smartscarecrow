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

import '../services/pi_wifi_open.dart'
    if (dart.library.js_interop) '../services/pi_wifi_open_web.dart'
    show requestSeason;
part 'season_card.dart';

const panel = Color(0xff1b322b),
    edge = Color(0xff38574b),
    ink = Color(0xffeffbf2),
    green = Color(0xffa8ebbc),
    muted = Color(0xffb4ccc2),
    mint = Color(0xff1b4b3b),
    paper = Color(0xff10221e),
    amber = Color(0xff513917),
    gold = Color(0xffffd196);
const gap = SizedBox(height: 14);
const bold = TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ink);
Widget note(String text) =>
    Text(text, style: const TextStyle(fontSize: 14, color: muted, height: 1.5));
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
bool grainReview(CropAnalysis a) {
  if (a.hybrid['damage'] == 'GRAIN_ANOMALY') return true;
  // Older reports had no grain-specific observation. Flag ambiguous descriptions for review.
  if (a.hybrid['harvest'] != 'RIPE_PANICLES' ||
      !const {'NONE', 'FEEDING_PESTS'}.contains(a.hybrid['damage']))
    return false;
  return a.visibleEvidence.any(
    (line) =>
        RegExp(
          r'\b(dark|black)\b.{0,45}\b(growths?|round|balls?|lumps?|smut)\b',
          caseSensitive: false,
        ).hasMatch(line) &&
        RegExp(
          r'grain|panicle|spikelet',
          caseSensitive: false,
        ).hasMatch(line) &&
        !RegExp(
          r'\b(no|without|absent)\b',
          caseSensitive: false,
        ).hasMatch(line),
  );
}

bool suspect(CropAnalysis a) =>
    a.classification == 'PEST_INFESTED' || grainReview(a);
String stageLabel(CropAnalysis a) =>
    grainReview(a) && a.hybrid['harvest'] == 'RIPE_PANICLES'
    ? 'Ripening signs visible'
    : switch (a.hybrid['harvest']) {
        'RIPE_PANICLES' =>
          a.hybrid['timing_warning'] != null
              ? 'Early ripening signs · verify in field'
              : 'Ready to harvest',
        'ACTIVE_HARVEST' => 'Harvesting',
        'COLLECTED_CROP' => 'Harvested crop',
        _ => '',
      };
String result(CropAnalysis a) => grainReview(a)
    ? 'Possible grain damage'
    : switch (a.classification) {
        'HEALTHY' when a.hybrid['timing_warning'] != null => 'Check crop stage',
        'HEALTHY' => 'Healthy rice',
        'HARVESTING' =>
          stageLabel(a).isEmpty ? 'Ripening or harvest signs' : stageLabel(a),
        'PEST_INFESTED' => 'Pest infested (damage flag)',
        _ =>
          a.hybrid['quality'] == 'NOT_RICE'
              ? 'No rice field'
              : 'New photo needed',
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
      Icons.grid_view_outlined,
      Icons.shield_outlined,
      Icons.spa_outlined,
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
            fontSize: wide || MediaQuery.sizeOf(context).width > 400 ? 14 : 11,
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
              vertical: 10,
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
      color: panel,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
        child: col([
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: const Color(0xff103e30),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const SizedBox.square(
                  dimension: 24,
                  child: CustomPaint(painter: _Wheat()),
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(child: Text('Smart Scarecrow', style: bold)),
              if (wide) nav,
              if (wide) const Spacer(),
              TextButtonTheme(
                data: TextButtonThemeData(
                  style: TextButton.styleFrom(
                    foregroundColor: ink,
                    side: const BorderSide(color: edge),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    minimumSize: const Size(0, 46),
                  ),
                ),
                child: const PiWifiButton(),
              ),
            ],
          ),
          if (!wide) ...[const SizedBox(height: 8), nav],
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
          const SizedBox(
            height: 31,
            child: VerticalDivider(color: edge, width: 20, thickness: 1),
          ),
          const SizedBox.square(
            dimension: 31,
            child: CustomPaint(painter: _Humidity()),
          ),
          const SizedBox(width: 3),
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

  String stamp(DateTime time, {bool full = false}) {
    final t = time.toUtc().add(const Duration(hours: 8));
    final clock =
        '${t.hour % 12 == 0 ? 12 : t.hour % 12}:${t.minute.toString().padLeft(2, "0")} ${t.hour < 12 ? "AM" : "PM"}';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return full ? '${months[t.month - 1]} ${t.day} · $clock PHT' : clock;
  }

  Widget summary(CropAnalysis? a) {
    final pinned = s.uploadName != null;
    final waiting = s.awaitingUpload;
    final pending = a != null && suspect(a) && status(a) == 'Needs review';
    return box(
      col([
        if (waiting) ...[
          const LinearProgressIndicator(),
          gap,
          note('Waiting for the Pi to analyze this upload…'),
        ] else if (a == null)
          note('Waiting for a crop report.')
        else
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox.square(
                  dimension: MediaQuery.sizeOf(context).width < 400 ? 56 : 78,
                  child: AnalysisImage(analysis: a),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: col([
                  Wrap(
                    spacing: 8,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      pill(
                        '●  ${suspect(a) ? status(a) : result(a)}',
                        pending: pending,
                      ),
                      if (pinned)
                        Tooltip(
                          message: 'Show latest',
                          child: InkWell(
                            onTap: s.showLatestReport,
                            child: note(
                              'Pinned upload · ${stamp(a.capturedAt ?? a.analyzedAt)}',
                            ),
                          ),
                        )
                      else
                        note(
                          '${a.source == "camera" ? "Field camera" : "Latest report"} · ${stamp(a.capturedAt ?? a.analyzedAt)}',
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(area(a.zone), style: bold.copyWith(fontSize: 20)),
                  note('Report #${a.displayAnalysisId} · ${result(a)}'),
                ]),
              ),
            ],
          ),
        if (a != null && !waiting) ...hybridNotes(a),
        gap,
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (a != null && !waiting)
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: mint,
                  foregroundColor: green,
                ),
                onPressed: () => go(2, id: a.analysisId),
                icon: const Icon(Icons.chevron_right),
                label: Text(pending ? 'Review' : 'View'),
              ),
            if (pinned && waiting)
              IconButton(
                tooltip: 'Show latest',
                onPressed: s.showLatestReport,
                icon: const Icon(Icons.update, size: 20),
              ),
            UploadAnalysisButton(
              connected: s.isEffectivelyConnected,
              compact: true,
            ),
          ],
        ),
      ]),
    );
  }

  Widget timeline(CropAnalysis a) {
    final tr = treatment(a);
    final done = tr?.elapsedDays(DateTime.now()) ?? 0;
    final label = tr == null
        ? 'Awaiting treatment'
        : done == 7
        ? 'Ready for reassessment'
        : 'Day ${done + 1} of 7';
    return col([
      Row(
        children: [
          Expanded(
            child: col([
              Text(tr?.area ?? area(a.zone), style: bold),
              note('Report #${a.displayAnalysisId} · $label'),
            ]),
          ),
          TextButton.icon(
            onPressed: () => go(2, id: a.analysisId),
            icon: const Icon(Icons.chevron_right),
            label: const Text('Open'),
          ),
        ],
      ),
      if (tr != null) ...[
        const SizedBox(height: 8),
        Row(
          children: List.generate(7, (i) {
            final current = i == done;
            return Expanded(
              child: Center(
                child: FittedBox(
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        width: 2,
                        color: current ? Colors.amber : Colors.transparent,
                      ),
                    ),
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: i < done
                          ? const Color(0xff19734d)
                          : current
                          ? Colors.amber
                          : paper,
                      child: i < done
                          ? const Icon(Icons.check, size: 17, color: ink)
                          : Text(
                              '${i + 1}',
                              style: TextStyle(
                                color: current ? paper : muted,
                                fontSize: 14,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ],
    ]);
  }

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
      Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title('Field overview'),
                    note(stamp(DateTime.now(), full: true)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(fit: BoxFit.scaleDown, child: climate()),
            ),
          ),
        ],
      ),
      gap,
      const LiveCameraCard(compact: true),
      gap,
      SeasonCard(owner: widget.owner, remote: s.telemetry['crop_season']),
      gap,
      summary(all.firstOrNull),
      gap,
      box(
        col([
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Treatment',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => go(2),
                icon: const Icon(Icons.spa_outlined),
                label: const Text('Crop health'),
              ),
            ],
          ),
          if (tracked.isEmpty) ...[
            const Divider(),
            note('No confirmed cases in the available reports.'),
          ],
          for (final a in tracked) ...[const Divider(height: 24), timeline(a)],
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
          if (widget.owner != 'guest')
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

  List<Widget> hybridNotes(CropAnalysis a) {
    final h = a.hybrid;
    if (h.isEmpty) return [];
    final cycle = h['cycle'];
    final boxes = h['boxes'] is List ? h['boxes'] as List : const [];
    return [
      if (stageLabel(a).isNotEmpty &&
          (grainReview(a) || a.classification != 'HARVESTING'))
        note('Field stage - ${stageLabel(a)}'),
      if (cycle is Map && cycle['day'] != null)
        note(
          'At capture - day ${cycle['day']} of ${cycle['days']} from sowing - ${cycle['expected']} (estimated)',
        ),
      if (h['timing_warning'] != null)
        Text(h['timing_warning'], style: const TextStyle(color: gold)),
      if (grainReview(a))
        note(
          'Inspect the affected grains. The cause and harvest readiness are unconfirmed.',
        )
      else if (h['check'] != null)
        Text(h['check'], style: const TextStyle(color: green)),
      for (final b in boxes)
        if (b is Map && b['score'] is num)
          note(
            'YOLO - ${patchPosition(b)} - ${((b['score'] as num) * 100).round()}%',
          ),
      if (suspect(a))
        note('Damage category only. Check the cause before treatment.'),
    ];
  }

  String patchPosition(Map b) {
    final x = (b['left'] + b['right']) / 2, y = (b['top'] + b['bottom']) / 2;
    final row = y < .333
        ? 'upper'
        : y > .667
        ? 'lower'
        : 'middle';
    final column = x < .333
        ? 'left'
        : x > .667
        ? 'right'
        : 'center';
    return '$row $column of image';
  }

  Widget markedPhoto(CropAnalysis a, double height) {
    final count = damageRects(a).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          onTap: () => showDialog<void>(
            context: context,
            builder: (ctx) => Dialog.fullscreen(
              backgroundColor: Colors.black,
              child: SafeArea(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    InteractiveViewer(maxScale: 8, child: DamagePhoto(a)),
                    const Positioned(
                      top: 8,
                      right: 8,
                      child: CloseButton(color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ColoredBox(
              color: paper,
              child: SizedBox(height: height, child: DamagePhoto(a)),
            ),
          ),
        ),
        if (suspect(a))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: note(
              count == 0
                  ? 'Damage location unavailable'
                  : 'Red boxes · ${a.hybrid["box_source"] == "gemini" ? "Gemini" : "YOLO"} estimates · Tap to zoom',
            ),
          ),
      ],
    );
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
        markedPhoto(a, 242),
        gap,
        Text('AI assessment · ${result(a)}', style: bold),
        ...hybridNotes(a),
        if (grainReview(a))
          ExpansionTile(
            title: const Text('Original AI observations'),
            children: [
              Text(a.reason),
              for (final v in a.visibleEvidence) note('• $v'),
            ],
          )
        else ...[
          Text(a.reason),
          for (final v in a.visibleEvidence) note('• $v'),
        ],
        gap,
        if (a.capturedAt != null)
          note('${a.captureLabel} · ${date(a.capturedAt!)}'),
        note('Analyzed · ${date(a.analyzedAt)} · Confidence ${a.confidence}%'),
        if (suspect(a)) ...[
          const Divider(height: 30),
          if (tr == null && (st == 'Needs review' || st == 'Review later')) ...[
            Text(
              grainReview(a)
                  ? 'Did you confirm grain damage?'
                  : 'Did you find pests in this area?',
              style: bold,
            ),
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
            const Text(
              'Treatment',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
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
                        color: chosen.analysisId == a.analysisId ? mint : panel,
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
        for (final a in all.where((item) => item.isRiceField))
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
        'Rice field reports only · Local time · Last 500 bird events on this browser.',
      ),
      gap,
      if (events.isEmpty) box(note('No events yet.')),
      for (final e in events)
        Card(
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                  e.$4 == null ? Icons.flutter_dash : Icons.grass,
                  color: green,
                ),
                title: Text(e.$2),
                subtitle: Text('${date(e.$1)} · ${e.$3}'),
                trailing: e.$4 == null ? null : const Icon(Icons.chevron_right),
                onTap: e.$4 == null ? null : () => go(2, id: e.$4!.analysisId),
              ),
              if (e.$4 != null &&
                  suspect(e.$4!) &&
                  e.$2 != 'Treatment recorded')
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: markedPhoto(e.$4!, 180),
                ),
            ],
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final all = records;
    final theme = ThemeData.dark(useMaterial3: true);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: green,
          onPrimary: paper,
          outlineVariant: edge,
          onSurface: ink,
          surface: panel,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          margin: EdgeInsets.zero,
          color: panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xff38574b)),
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
                        padding: EdgeInsets.all(width < 600 ? 16 : 20),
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

class _Humidity extends CustomPainter {
  const _Humidity();
  @override
  void paint(Canvas c, Size size) {
    final p = Paint()..color = const Color(0xff62b9fc);
    c.drawPath(
      Path()
        ..moveTo(19, 1)
        ..quadraticBezierTo(40, 28, 19, 30)
        ..quadraticBezierTo(-2, 28, 19, 1),
      p,
    );
    p
      ..color = paper
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    c.drawLine(const Offset(16, 15), const Offset(22, 8), p);
    c.drawCircle(const Offset(16, 9), 1.2, p);
    c.drawCircle(const Offset(22, 14), 1.2, p);
    for (final h in [20.0, 25.0]) {
      final wave = Path()
        ..moveTo(2, h)
        ..cubicTo(9, h - 4, 10, h + 4, 16, h)
        ..quadraticBezierTo(19, h - 2, 23, h);
      c.drawPath(
        wave,
        p
          ..color = paper
          ..strokeWidth = 5,
      );
      c.drawPath(
        wave,
        p
          ..color = const Color(0xff62b9fc)
          ..strokeWidth = 1.8,
      );
    }
  }

  @override
  bool shouldRepaint(_Humidity old) => false;
}

class _Wheat extends CustomPainter {
  const _Wheat();
  @override
  void paint(Canvas c, Size size) {
    final p = Paint()
      ..color = const Color(0xffd7f18d)
      ..strokeWidth = 1.3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    c.translate(12, 12);
    c.rotate(.7854);
    c.drawLine(const Offset(0, 12), const Offset(0, -6), p);
    c.drawOval(const Rect.fromLTWH(-2, -12, 4, 6), p);
    for (final side in [-1, 1]) {
      c.save();
      c.scale(side.toDouble(), 1);
      for (double y = -1; y <= 7; y += 4) {
        c.drawPath(
          Path()
            ..moveTo(0, y)
            ..quadraticBezierTo(0, y - 4, 5, y - 5)
            ..quadraticBezierTo(5, y, 0, y),
          p,
        );
      }
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_Wheat old) => false;
}
