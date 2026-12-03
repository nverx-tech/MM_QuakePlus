import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

/// Main source: EMSC (European-Mediterranean Seismological Centre).
/// It includes reports from India's and Thailand's seismic networks, so it
/// lists many more small Myanmar quakes than USGS does.
String emscUrl() {
  final start = DateTime.now().toUtc().subtract(const Duration(days: 30));
  final day = start.toIso8601String().substring(0, 10);
  return 'https://www.seismicportal.eu/fdsnws/event/1/query?format=json'
      '&minlatitude=$minLat&maxlatitude=$maxLat'
      '&minlongitude=$minLon&maxlongitude=$maxLon'
      '&starttime=$day&orderby=time&limit=1000';
}

/// Backup source if EMSC is down: USGS (mostly M4+ outside the US).
const String usgsUrl =
    'https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/2.5_month.geojson';

/// Rough bounding box around Myanmar. It also catches border areas of
/// Thailand, Laos, China, India and Bangladesh.
const double minLat = 9.0;
const double maxLat = 28.5;
const double minLon = 92.0;
const double maxLon = 101.0;

/// Show "Are you OK?" if the newest quake happened within this window.
const Duration alertWindow = Duration(minutes: 5);

/// How often the app checks for new data.
const Duration refreshInterval = Duration(minutes: 1);

// ---------------------------------------------------------------------------

void main() => runApp(const EarthquakeApp());

enum SafetyStatus { checking, safe, earthquake }

class EarthquakeApp extends StatelessWidget {
  const EarthquakeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Myanmar Earthquake Tracker',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.green, useMaterial3: true),
      home: const EarthquakeHomePage(),
    );
  }
}

/// One earthquake, with every number safely converted to double/int.
class Quake {
  final String id;
  final String place;
  final double mag;
  final double lat;
  final double lon;
  final double depthKm;
  final DateTime time;
  final String magType;

  const Quake({
    required this.id,
    required this.place,
    required this.mag,
    required this.lat,
    required this.lon,
    required this.depthKm,
    required this.time,
    this.magType = '',
  });

  static double _toDouble(dynamic v) {
    if (v is num) return v.toDouble(); // handles both int and double
    return double.tryParse('$v') ?? 0.0;
  }

  /// "MEGHALAYA - ASSAM REGION, INDIA" -> "Meghalaya - Assam Region, India"
  static String _titleCase(String s) {
    if (s != s.toUpperCase()) return s;
    return s.toLowerCase().replaceAllMapped(
        RegExp(r"(^|[\s\-,(])([a-z])"),
        (m) => '${m[1]}${m[2]!.toUpperCase()}');
  }

  /// Reads one GeoJSON feature from either EMSC or USGS.
  static Quake? fromFeature(dynamic f) {
    try {
      final props = f['properties'] as Map<String, dynamic>;
      final coords = f['geometry']['coordinates'] as List;
      final rawTime = props['time'];
      // USGS gives milliseconds; EMSC gives an ISO date string.
      final time = rawTime is num
          ? DateTime.fromMillisecondsSinceEpoch(rawTime.toInt())
          : DateTime.parse('$rawTime').toLocal();
      final depth = props['depth'] != null
          ? _toDouble(props['depth'])
          : (coords.length > 2 ? _toDouble(coords[2]).abs() : 0.0);
      final place = (props['place'] ?? props['flynn_region'] ?? 'Unknown location')
          .toString();
      return Quake(
        id: '${f['id'] ?? props['unid']}',
        place: _titleCase(place),
        mag: _toDouble(props['mag']),
        lon: _toDouble(coords[0]),
        lat: _toDouble(coords[1]),
        depthKm: depth,
        time: time,
        magType: '${props['magtype'] ?? props['magType'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }

  bool get inMyanmar =>
      lat >= minLat && lat <= maxLat && lon >= minLon && lon <= maxLon;

  /// Cities sorted by distance from this quake.
  List<({City city, double km})> nearestCities() {
    final list = [
      for (final c in cities) (city: c, km: distanceKm(lat, lon, c.lat, c.lon))
    ]..sort((a, b) => a.km.compareTo(b.km));
    return list;
  }

  /// "42 km NE of Mandalay"
  String get nicePlace {
    final n = nearestCities().first;
    if (n.km < 10) return 'Near ${n.city.name}';
    final dir = compass(n.city.lat, n.city.lon, lat, lon);
    return '${n.km.round()} km $dir of ${n.city.name}';
  }
}

// ---------------------------------------------------------------------------
// Places, distances and directions
// ---------------------------------------------------------------------------

class City {
  final String name;
  final double lat;
  final double lon;
  const City(this.name, this.lat, this.lon);
}

/// Main towns in Myanmar plus big towns just across the border.
const List<City> cities = [
  City('Yangon', 16.841, 96.174),
  City('Mandalay', 21.959, 96.089),
  City('Naypyidaw', 19.763, 96.079),
  City('Bago', 17.335, 96.481),
  City('Mawlamyine', 16.491, 97.628),
  City('Pathein', 16.779, 94.732),
  City('Taunggyi', 20.789, 97.038),
  City('Sittwe', 20.146, 92.898),
  City('Myitkyina', 25.387, 97.396),
  City('Monywa', 22.108, 95.136),
  City('Magway', 20.150, 94.933),
  City('Lashio', 22.936, 97.750),
  City('Sagaing', 21.879, 95.980),
  City('Dawei', 14.082, 98.192),
  City('Hakha', 22.642, 93.605),
  City('Loikaw', 19.674, 97.209),
  City('Hpa-An', 16.891, 97.633),
  City('Kalay', 23.189, 94.058),
  City('Pyay', 18.825, 95.222),
  City('Myeik', 12.439, 98.600),
  City('Bhamo', 24.267, 97.233),
  City('Meiktila', 20.878, 95.858),
  City('Kengtung', 21.292, 99.608),
  City('Hkamti', 26.000, 95.700),
  City('Chiang Mai', 18.788, 98.985),
  City('Chiang Rai', 19.911, 99.841),
  City('Imphal', 24.817, 93.937),
  City('Aizawl', 23.727, 92.718),
  City('Kohima', 25.675, 94.109),
  City('Shillong', 25.579, 91.893),
  City('Chittagong', 22.357, 91.783),
  City('Ruili', 24.012, 97.851),
  City('Tengchong', 25.022, 98.490),
];

double _rad(double d) => d * math.pi / 180;

/// Great-circle distance in km.
double distanceKm(double lat1, double lon1, double lat2, double lon2) {
  final dLat = _rad(lat2 - lat1);
  final dLon = _rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(_rad(lat1)) * math.cos(_rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 6371 * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// Direction from point 1 to point 2, e.g. "NE".
String compass(double lat1, double lon1, double lat2, double lon2) {
  final y = math.sin(_rad(lon2 - lon1)) * math.cos(_rad(lat2));
  final x = math.cos(_rad(lat1)) * math.sin(_rad(lat2)) -
      math.sin(_rad(lat1)) * math.cos(_rad(lat2)) * math.cos(_rad(lon2 - lon1));
  final deg = (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  return dirs[((deg + 22.5) ~/ 45) % 8];
}

/// Badge colours by how a quake feels.
Color magColor(double m) {
  if (m < 3) return Colors.blueGrey.shade400;
  if (m < 4) return Colors.amber.shade600;
  if (m < 5) return Colors.orange.shade800;
  return Colors.red.shade700;
}

Color magTextColor(double m) => m >= 3 && m < 4 ? Colors.black87 : Colors.white;

String magLabel(double m) {
  if (m < 3) return 'Rarely felt';
  if (m < 4) return 'Often felt, no damage';
  if (m < 5) return 'Felt widely, light damage possible';
  if (m < 6) return 'Can damage weak buildings';
  return 'Strong, can cause serious damage';
}

class EarthquakeHomePage extends StatefulWidget {
  const EarthquakeHomePage({super.key});

  @override
  State<EarthquakeHomePage> createState() => _EarthquakeHomePageState();
}

class _EarthquakeHomePageState extends State<EarthquakeHomePage> {
  List<Quake> _quakes = [];
  bool _loading = true;
  String? _error;
  SafetyStatus _status = SafetyStatus.checking;
  Quake? _alertQuake;
  String? _acknowledgedId;
  DateTime? _lastChecked;
  String _source = '';
  double _minMag = 0; // list filter: 0 = all, 3 = M3+, 4 = M4+
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _fetch();
    _timer = Timer.periodic(refreshInterval, (_) => _fetch());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<List<dynamic>> _download(String url) async {
    final res = await http
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 20));
    if (res.statusCode == 204) return const []; // no quakes found
    if (res.statusCode != 200) {
      throw Exception('Server returned ${res.statusCode}');
    }
    final data = json.decode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    return (data['features'] as List?) ?? const [];
  }

  Future<void> _fetch() async {
    try {
      List<dynamic> features;
      String source;
      try {
        features = await _download(emscUrl());
        source = 'EMSC';
      } catch (_) {
        features = await _download(usgsUrl);
        source = 'USGS';
      }
      final quakes = features
          .map(Quake.fromFeature)
          .whereType<Quake>()
          .where((q) => q.inMyanmar)
          .toList()
        ..sort((a, b) => b.time.compareTo(a.time));

      if (!mounted) return;
      setState(() {
        _quakes = quakes;
        _loading = false;
        _error = null;
        _lastChecked = DateTime.now();
        _source = source;
        _updateStatus();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load earthquake data.\n$e';
      });
    }
  }

  void _updateStatus() {
    Quake? recent;
    if (_quakes.isNotEmpty &&
        DateTime.now().difference(_quakes.first.time) <= alertWindow) {
      recent = _quakes.first;
    }
    if (recent != null && recent.id != _acknowledgedId) {
      _alertQuake = recent;
      _status = SafetyStatus.earthquake;
    } else if (_alertQuake?.id != 'simulated') {
      _alertQuake = null;
      _status = SafetyStatus.safe;
    }
  }

  void _simulateQuake() {
    setState(() {
      _alertQuake = Quake(
        id: 'simulated',
        place: 'Simulated test quake near Mandalay',
        mag: 5.4,
        lat: 21.97,
        lon: 96.08,
        depthKm: 10,
        time: DateTime.now(),
      );
      _status = SafetyStatus.earthquake;
    });
  }

  void _imOk() {
    setState(() {
      _acknowledgedId = _alertQuake?.id;
      _alertQuake = null;
      _status = SafetyStatus.safe;
    });
  }

  void _needHelp() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stay safe'),
        content: const Text(
          '• Call your local emergency services.\n'
          '• Move to an open area away from buildings, walls and power lines.\n'
          '• Expect aftershocks. Drop, cover and hold on if shaking starts again.\n'
          '• Let family know where you are.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Myanmar Earthquake Tracker'),
        actions: [
          IconButton(
            tooltip: 'Simulate an earthquake alert',
            icon: const Icon(Icons.science_outlined),
            onPressed: _simulateQuake,
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              setState(() => _loading = true);
              _fetch();
            },
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && _quakes.isEmpty) {
      return const Center(child: _CheckingAnimation());
    }
    if (_error != null && _quakes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.wifi_off, size: 64, color: Colors.red),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton(onPressed: _fetch, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _fetch,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            child: _status == SafetyStatus.earthquake
                ? _buildEarthquakePanel()
                : _buildSafePanel(),
          ),
          if (_lastChecked != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Last checked ${DateFormat('HH:mm:ss').format(_lastChecked!)}'
                ' · source $_source · updates every ${refreshInterval.inMinutes} min',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(
              'Earthquakes near Myanmar · past 30 days',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          _buildFilter(),
          ..._buildGroupedList(),
        ],
      ),
    );
  }

  Widget _buildSafePanel() {
    return Container(
      key: const ValueKey('safe'),
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          PulsingIcon(icon: Icons.verified_user, color: Colors.green.shade600),
          const SizedBox(height: 12),
          Text(
            'You are safe',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.bold,
              color: Colors.green.shade800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'No earthquakes in the last ${alertWindow.inMinutes} minutes',
            style: TextStyle(color: Colors.green.shade900),
          ),
        ],
      ),
    );
  }

  Widget _buildEarthquakePanel() {
    final q = _alertQuake;
    return Container(
      key: const ValueKey('quake'),
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.red.shade300, width: 2),
      ),
      child: Column(
        children: [
          ShakingIcon(icon: Icons.house_rounded, color: Colors.red.shade700),
          const SizedBox(height: 12),
          Text(
            'Earthquake detected!',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: Colors.red.shade800,
            ),
          ),
          const SizedBox(height: 4),
          const Text('Are you OK?', style: TextStyle(fontSize: 20)),
          if (q != null) ...[
            const SizedBox(height: 8),
            Text(
              'M${q.mag.toStringAsFixed(1)} · ${q.nicePlace}\n${_timeAgo(q.time)}',
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: _needHelp,
                icon: const Icon(Icons.sos),
                label: const Text('I need help'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.green),
                onPressed: _imOk,
                icon: const Icon(Icons.check),
                label: const Text("I'm OK"),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFilter() {
    int count(double m) => _quakes.where((q) => q.mag >= m).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: SegmentedButton<double>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: 0, label: Text('All (${count(0)})')),
          ButtonSegment(value: 3, label: Text('M3+ (${count(3)})')),
          ButtonSegment(value: 4, label: Text('M4+ (${count(4)})')),
        ],
        selected: {_minMag},
        onSelectionChanged: (v) => setState(() => _minMag = v.first),
      ),
    );
  }

  String _dayLabel(DateTime t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat('EEE d MMM').format(t);
  }

  List<Widget> _buildGroupedList() {
    final shown = _quakes.where((q) => q.mag >= _minMag).toList();
    if (shown.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _quakes.isEmpty
                ? 'No earthquakes recorded in this area in the past 30 days.'
                : 'No earthquakes of this size in the past 30 days.',
            textAlign: TextAlign.center,
          ),
        ),
      ];
    }
    final widgets = <Widget>[];
    String? lastDay;
    for (final q in shown) {
      final day = _dayLabel(q.time);
      if (day != lastDay) {
        widgets.add(Container(
          width: double.infinity,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Text(
            day.toUpperCase(),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ));
        lastDay = day;
      } else {
        widgets.add(const Divider(height: 1, indent: 88));
      }
      widgets.add(_buildQuakeRow(q));
    }
    return widgets;
  }

  Widget _magBadge(double m, {double size = 56}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: magColor(m),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            m.toStringAsFixed(1),
            style: TextStyle(
              color: magTextColor(m),
              fontSize: size * 0.36,
              fontWeight: FontWeight.w800,
              height: 1.0,
            ),
          ),
          Text(
            'MAG',
            style: TextStyle(
              color: magTextColor(m).withOpacity(0.8),
              fontSize: size * 0.16,
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuakeRow(Quake q) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => _showDetails(q),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            _magBadge(q.mag),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          q.nicePlace,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(_timeAgo(q.time), style: theme.textTheme.bodySmall),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Depth ${q.depthKm.toStringAsFixed(0)} km · '
                    '${DateFormat('EEE d MMM, HH:mm').format(q.time)}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showDetails(Quake q) {
    final near = q.nearestCities().take(3).toList();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        final theme = Theme.of(context);
        Widget row(String label, String value) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 110,
                    child: Text(label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant)),
                  ),
                  Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
                ],
              ),
            );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _magBadge(q.mag, size: 64),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(q.nicePlace,
                              style: theme.textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(magLabel(q.mag), style: theme.textTheme.bodyMedium),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                row('Time',
                    '${DateFormat('EEEE d MMMM yyyy, HH:mm').format(q.time)} (${_timeAgo(q.time)})'),
                row('Magnitude',
                    '${q.mag.toStringAsFixed(1)}${q.magType.isEmpty ? '' : ' (${q.magType})'}'),
                row('Depth', '${q.depthKm.toStringAsFixed(0)} km'),
                row('Region', q.place),
                row('Coordinates',
                    '${q.lat.toStringAsFixed(3)}, ${q.lon.toStringAsFixed(3)}'),
                row('Nearest towns',
                    near.map((n) => '${n.city.name} ${n.km.round()} km').join('\n')),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('Open in Google Maps'),
                    onPressed: () => launchUrl(
                      Uri.parse(
                          'https://www.google.com/maps/search/?api=1&query=${q.lat},${q.lon}'),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _timeAgo(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} days ago';
  }
}

// ---------------------------------------------------------------------------
// Animations (built in, no asset files needed)
// ---------------------------------------------------------------------------

/// Icon that gently breathes, with rings rippling outward.
class PulsingIcon extends StatefulWidget {
  final IconData icon;
  final Color color;
  final double size;

  const PulsingIcon({
    super.key,
    required this.icon,
    required this.color,
    this.size = 90,
  });

  @override
  State<PulsingIcon> createState() => _PulsingIconState();
}

class _PulsingIconState extends State<PulsingIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2000),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _ring(double p) {
    final d = widget.size * (1 + 0.9 * p);
    return Opacity(
      opacity: (1 - p).clamp(0.0, 1.0),
      child: Container(
        width: d,
        height: d,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: widget.color, width: 3),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size * 2,
      height: widget.size * 2,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final t = _c.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              _ring(t),
              _ring((t + 0.5) % 1.0),
              Transform.scale(
                scale: 1 + 0.07 * math.sin(t * 2 * math.pi),
                child: child,
              ),
            ],
          );
        },
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
          child: Icon(widget.icon, color: Colors.white, size: widget.size * 0.55),
        ),
      ),
    );
  }
}

/// Icon that shakes side to side like the ground is moving.
class ShakingIcon extends StatefulWidget {
  final IconData icon;
  final Color color;
  final double size;

  const ShakingIcon({
    super.key,
    required this.icon,
    required this.color,
    this.size = 110,
  });

  @override
  State<ShakingIcon> createState() => _ShakingIconState();
}

class _ShakingIconState extends State<ShakingIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _c.value;
        // Shake hard for the first 60% of each cycle, then pause briefly.
        final strength = t < 0.6 ? math.sin(t / 0.6 * math.pi) : 0.0;
        final wobble = math.sin(t * 2 * math.pi * 8) * strength;
        return Transform.translate(
          offset: Offset(wobble * 10, 0),
          child: Transform.rotate(angle: wobble * 0.08, child: child),
        );
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(widget.icon, size: widget.size, color: widget.color),
          Container(
            width: widget.size * 1.2,
            height: 6,
            decoration: BoxDecoration(
              color: widget.color.withOpacity(0.5),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ],
      ),
    );
  }
}

/// Spinning radar shown while the first data loads.
class _CheckingAnimation extends StatelessWidget {
  const _CheckingAnimation();

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 80,
          height: 80,
          child: CircularProgressIndicator(strokeWidth: 6),
        ),
        SizedBox(height: 16),
        Text('Checking for earthquakes…', style: TextStyle(fontSize: 18)),
      ],
    );
  }
}
