part of 'field_watch.dart';

DateTime phtDay(DateTime at) {
  final t = at.toUtc().add(const Duration(hours: 8));
  return DateTime.utc(t.year, t.month, t.day);
}

String isoDay(DateTime t) => t.toIso8601String().substring(0, 10);
String phase(int remaining) => remaining < 0
    ? 'Past estimate'
    : remaining == 0
    ? 'Estimated maturity'
    : remaining <= 30
    ? 'Ripening'
    : remaining <= 65
    ? 'Reproductive'
    : 'Vegetative';

class SeasonCard extends StatefulWidget {
  const SeasonCard({super.key, required this.owner, required this.remote});
  final String owner;
  final dynamic remote;
  @override
  State<SeasonCard> createState() => _SeasonCardState();
}

class _SeasonCardState extends State<SeasonCard> {
  Map<String, dynamic>? plan;
  String? notice;
  bool busy = false;
  String get keyName => 'rice-calendar-v1-${widget.owner}';
  @override
  void initState() {
    super.initState();
    try {
      plan = jsonDecode(loadLabel(keyName) ?? 'null');
    } catch (_) {}
    if (widget.remote is Map) plan = Map<String, dynamic>.from(widget.remote);
  }

  @override
  void didUpdateWidget(SeasonCard old) {
    super.didUpdateWidget(old);
    if (widget.remote is Map &&
        jsonEncode(widget.remote) != jsonEncode(old.remote)) {
      plan = Map<String, dynamic>.from(widget.remote);
      saveLabel(keyName, jsonEncode(plan));
    }
  }

  Future<void> sync(Map<String, dynamic> args) async {
    setState(() {
      busy = true;
      notice = 'Waiting for the Pi…';
    });
    try {
      final response = await requestSeason(args);
      if (!mounted) return;
      if (!response.containsKey('season')) {
        notice = 'Not saved. Load the current season first.';
        return;
      }
      final data = response['season'];
      plan = data == null ? null : Map<String, dynamic>.from(data);
      saveLabel(keyName, jsonEncode(plan));
      notice = plan == null
          ? 'No season set on the Pi.'
          : args.isEmpty
          ? 'Loaded from Pi'
          : 'Saved on Pi';
    } catch (_) {
      notice =
          'No confirmation. Connect via Pi Wi-Fi → Bluetooth, then load from Pi.';
    } finally {
      if (mounted)
        setState(() {
          busy = false;
        });
    }
  }

  Future<void> edit() async {
    final today = phtDay(DateTime.now());
    DateTime? start = plan == null ? null : DateTime.parse(plan!['start']);
    var days = plan?['days']?.toString() ?? '90',
        age = plan?['age']?.toString() ?? '0';
    bool transplant = age != '0', next = false;
    String? error;
    final data = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          title: const Text('Rice calendar'),
          content: SingleChildScrollView(
            child: col([
              if (plan != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Start another season'),
                  value: next,
                  onChanged: (v) => refresh(() {
                    next = v;
                    start = null;
                  }),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Transplanted rice'),
                value: transplant,
                onChanged: (v) => refresh(() {
                  transplant = v;
                  start = null;
                }),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.calendar_month),
                label: Text(
                  start == null
                      ? (transplant
                            ? 'Select transplant date'
                            : 'Select sowing date')
                      : isoDay(start!),
                ),
                onPressed: () async {
                  final day = await showDatePicker(
                    context: ctx,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100, 12, 31),
                    initialDate: start ?? today,
                  );
                  if (day != null && ctx.mounted)
                    refresh(() {
                      start = day;
                    });
                },
              ),
              if (transplant)
                TextFormField(
                  initialValue: age,
                  key: const ValueKey('age'),
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Seedling age at transplant (days)',
                  ),
                  onChanged: (s) => refresh(() {
                    age = s;
                  }),
                ),
              TextFormField(
                initialValue: days,
                key: const ValueKey('days'),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Days from sowing to maturity',
                ),
                onChanged: (s) => refresh(() {
                  days = s;
                }),
              ),
              gap,
              const Text(
                '90 days is an example. Use the maturity period of your rice variety, including nursery days.',
              ),
              if (start != null &&
                  (int.tryParse(days) ?? 0) >= 70 &&
                  (int.tryParse(days) ?? 241) <= 240 &&
                  (!transplant ||
                      ((int.tryParse(age) ?? 0) > 0 &&
                          (int.tryParse(age) ?? 61) <= 60))) ...[
                gap,
                Text(
                  'Estimated maturity · ${isoDay(DateTime.utc(start!.year, start!.month, start!.day).add(Duration(days: int.parse(days) - (transplant ? int.parse(age) : 0))))}',
                  style: bold,
                ),
              ],
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final n = int.tryParse(days) ?? 0,
                    a = transplant ? (int.tryParse(age) ?? 0) : 0;
                if (start == null ||
                    n < 70 ||
                    n > 240 ||
                    a > 60 ||
                    a > n - 66 ||
                    (transplant && a < 1) ||
                    (next && isoDay(start!).compareTo(plan!['start']) <= 0)) {
                  refresh(
                    () => error =
                        'Check the date, maturity (70–240 days) and seedling age. New seasons must start later.',
                  );
                  return;
                }
                Navigator.pop(ctx, {
                  'start': isoDay(start!),
                  'days': n,
                  'age': a,
                  'replace': plan != null,
                  'new': next,
                });
              },
              child: Text(
                plan != null && !next ? 'Update season' : 'Save on Pi',
              ),
            ),
          ],
        ),
      ),
    );
    if (data != null && mounted) await sync(data);
  }

  @override
  Widget build(BuildContext context) {
    final p = plan;
    final today = phtDay(DateTime.now());
    final start = p == null ? today : DateTime.parse('${p['start']}T00:00:00Z');
    final n = (p?['days'] ?? 90) as int;
    final age = (p?['age'] ?? 0) as int;
    final elapsed = today.difference(start).inDays;
    final day = elapsed + age;
    final harvest = start.add(Duration(days: n - age));
    return box(
      col([
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Rice calendar', style: bold),
            Wrap(
              children: [
                IconButton(
                  tooltip: 'Load from Pi',
                  onPressed: busy ? null : () => sync({}),
                  icon: const Icon(Icons.sync),
                ),
                TextButton(
                  onPressed: busy ? null : edit,
                  child: Text(p == null ? 'Set planting date' : 'Edit'),
                ),
              ],
            ),
          ],
        ),
        if (p == null)
          note(
            'Set your planting date and variety duration to estimate harvest.',
          )
        else ...[
          Text(
            elapsed < 0
                ? 'Planting in ${-elapsed} days'
                : 'Day $day of $n from sowing · ${phase(n - day)}',
            style: bold.copyWith(color: green),
          ),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: elapsed < 0 ? 0 : (day / n).clamp(0, 1).toDouble(),
            minHeight: 7,
            color: green,
            backgroundColor: edge,
          ),
          const SizedBox(height: 8),
          note(
            '${age > 0 ? "Transplanted" : "Sown"} ${isoDay(start)} · Est. harvest ${isoDay(harvest)}',
          ),
          note(
            'Est. ripening from ${isoDay(harvest.subtract(const Duration(days: 30)))}',
          ),
          Text(
            elapsed < 0
                ? 'Schedule starts on the planting date'
                : day > n
                ? '${day - n} days past estimated maturity'
                : day == n
                ? 'Estimated maturity today'
                : '${n - day} days to estimated maturity',
            style: bold,
          ),
          note(
            'Check filled grain heads before harvest. The calendar is a guide.',
          ),
        ],
        if (notice != null) note(notice!),
      ]),
    );
  }
}
