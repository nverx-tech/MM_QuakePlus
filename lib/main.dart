import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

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

/// How often the app checks USGS for new data.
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

  const Quake({
    required this.id,
    required this.place,
    required this.mag,
    required this.lat,
    required this.lon,
    required this.depthKm,
    required this.time,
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
      );
    } catch (_) {
      return null;
    }
  }

  bool get inMyanmar =>
      lat >= minLat && lat <= maxLat && lon >= minLon && lon <= maxLon;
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
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'Earthquakes in Myanmar region · past 30 days (${_quakes.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          if (_quakes.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No earthquakes recorded in this area in the past 30 days.',
                textAlign: TextAlign.center,
              ),
            )
          else
            ..._quakes.map(_buildQuakeTile),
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
              'M${q.mag.toStringAsFixed(1)} · ${q.place}\n${_timeAgo(q.time)}',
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

  Widget _buildQuakeTile(Quake q) {
    final color = q.mag < 4.0
        ? Colors.green
        : q.mag < 5.0
            ? Colors.orange
            : Colors.red;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color,
          child: Text(
            q.mag.toStringAsFixed(1),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        title: Text(q.place, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          '${DateFormat('yyyy-MM-dd HH:mm').format(q.time)} (${_timeAgo(q.time)})\n'
          'Depth ${q.depthKm.toStringAsFixed(0)} km · '
          '${q.lat.toStringAsFixed(2)}, ${q.lon.toStringAsFixed(2)}',
        ),
        isThreeLine: true,
      ),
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
