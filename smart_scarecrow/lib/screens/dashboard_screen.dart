import 'package:flutter/material.dart';

import '../models/crop_analysis.dart';
import '../services/live_analysis_service.dart';
import '../widgets/analysis_image.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({required this.onOpenAnalysis, super.key});

  final VoidCallback onOpenAnalysis;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CropAnalysis>(
      valueListenable: liveAnalysisService,
      builder: (context, analysis, _) => _DashboardContent(
        analysis: analysis,
        connected: liveAnalysisService.isConnected,
        onOpenAnalysis: onOpenAnalysis,
      ),
    );
  }
}

class _DashboardContent extends StatelessWidget {
  const _DashboardContent({
    required this.analysis,
    required this.connected,
    required this.onOpenAnalysis,
  });

  final CropAnalysis analysis;
  final bool connected;
  final VoidCallback onOpenAnalysis;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            const SliverToBoxAdapter(child: _Header()),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
              sliver: SliverList.list(
                children: [
                  _SystemStatusCard(
                    connected: connected,
                    hasLiveResult: analysis.isLive,
                  ),
                  const SizedBox(height: 24),
                  const _SectionTitle(
                    title: 'Environmental sensors',
                    subtitle: 'Latest Raspberry Pi readings',
                  ),
                  const SizedBox(height: 12),
                  const _SensorGrid(),
                  const SizedBox(height: 24),
                  const _SectionTitle(
                    title: 'Latest Gemini scan',
                    subtitle: 'Image analyzed on the Raspberry Pi',
                  ),
                  const SizedBox(height: 12),
                  _AnalysisPreview(analysis: analysis, onOpen: onOpenAnalysis),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFFDDF1E3),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.agriculture_rounded,
              color: Color(0xFF267A4B),
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SMART SCARECROW',
                  style: TextStyle(
                    fontSize: 12,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF267A4B),
                  ),
                ),
                Text(
                  'Rice Field Monitor',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
          IconButton.filledTonal(
            onPressed: () {},
            icon: const Icon(Icons.notifications_none_rounded),
            tooltip: 'Notifications',
          ),
        ],
      ),
    );
  }
}

class _SystemStatusCard extends StatelessWidget {
  const _SystemStatusCard({
    required this.connected,
    required this.hasLiveResult,
  });

  final bool connected;
  final bool hasLiveResult;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF267A4B), Color(0xFF48A764)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33267A4B),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'SYSTEM STATUS',
                  style: TextStyle(
                    color: Color(0xFFD9F7E2),
                    fontSize: 11,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  connected
                      ? 'Connected to Raspberry Pi'
                      : 'Waiting for Raspberry Pi',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  hasLiveResult
                      ? 'Live mode · automatic updates enabled'
                      : 'Showing saved result while reconnecting',
                  style: const TextStyle(
                    color: Color(0xFFD9F7E2),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Icon(
            connected ? Icons.wifi_rounded : Icons.wifi_off_rounded,
            color: Colors.white,
            size: 38,
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: const TextStyle(color: Color(0xFF738077), fontSize: 12),
        ),
      ],
    );
  }
}

class _SensorGrid extends StatelessWidget {
  const _SensorGrid();

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.45,
      children: const [
        _SensorTile(
          icon: Icons.thermostat_rounded,
          label: 'Temperature',
          value: '30°C',
          tint: Color(0xFFFFEEE4),
          iconColor: Color(0xFFE76F42),
        ),
        _SensorTile(
          icon: Icons.water_drop_rounded,
          label: 'Humidity',
          value: '68%',
          tint: Color(0xFFE7F2FF),
          iconColor: Color(0xFF3786D1),
        ),
        _SensorTile(
          icon: Icons.grass_rounded,
          label: 'Soil moisture',
          value: '51%',
          tint: Color(0xFFEAF5E8),
          iconColor: Color(0xFF4A8E43),
        ),
        _SensorTile(
          icon: Icons.wb_sunny_rounded,
          label: 'Light',
          value: 'Daylight',
          tint: Color(0xFFFFF5D8),
          iconColor: Color(0xFFD89C16),
        ),
      ],
    );
  }
}

class _SensorTile extends StatelessWidget {
  const _SensorTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.tint,
    required this.iconColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color tint;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: tint,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: iconColor, size: 19),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xFF738077),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AnalysisPreview extends StatelessWidget {
  const _AnalysisPreview({required this.analysis, required this.onOpen});

  final CropAnalysis analysis;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final (badgeColor, badgeIcon) = switch (analysis.classification) {
      'HEALTHY' => (const Color(0xFF267A4B), Icons.eco_rounded),
      'HARVESTING' => (const Color(0xFFD18A12), Icons.agriculture_rounded),
      'PEST_INFESTED' => (const Color(0xFFE0483E), Icons.warning_amber_rounded),
      _ => (const Color(0xFF66736B), Icons.image_not_supported_rounded),
    };
    final badgeLabel = analysis.classification.replaceAll('_', ' ');

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: AnalysisImage(analysis: analysis),
              ),
              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      Icon(badgeIcon, color: Colors.white, size: 15),
                      const SizedBox(width: 5),
                      Text(
                        badgeLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                right: 12,
                bottom: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC13251B),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${analysis.confidence}% confidence',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.memory_rounded,
                      size: 17,
                      color: Color(0xFF267A4B),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        analysis.source,
                        style: const TextStyle(
                          color: Color(0xFF66736B),
                          fontSize: 12,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: onOpen,
                      child: const Text('View details'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
