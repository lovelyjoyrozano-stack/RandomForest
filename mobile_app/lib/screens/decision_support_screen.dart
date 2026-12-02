import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/farm_store.dart';
import '../widgets/navigation_sidebar.dart';

/// Mobile-only Decision Support view. Uses the same planting-advice endpoint
/// and existing farm selection as Climate Monitoring.
class DecisionSupportScreen extends StatefulWidget {
  const DecisionSupportScreen({super.key, this.isActive = true});

  final bool isActive;

  @override
  State<DecisionSupportScreen> createState() => _DecisionSupportScreenState();
}

class _DecisionSupportScreenState extends State<DecisionSupportScreen> {
  final FarmStore _store = FarmStore.instance;
  Map<String, dynamic>? _advice;
  bool _loading = false;
  String? _error;
  Timer? _refreshTimer;
  int _loadRequestId = 0;

  @override
  void initState() {
    super.initState();
    _load();
    _store.addListener(_farmChanged);
    _refreshTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted && widget.isActive && !_loading && _store.selected != null) _load();
    });
  }

  @override
  void didUpdateWidget(covariant DecisionSupportScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) _load();
  }

  @override
  void dispose() {
    _store.removeListener(_farmChanged);
    _refreshTimer?.cancel();
    _loadRequestId++;
    super.dispose();
  }

  void _farmChanged() {
    _loadRequestId++;
    if (widget.isActive) _load();
  }

  Future<void> _load() async {
    final farm = _store.selected;
    if (farm == null) {
      _loadRequestId++;
      if (mounted) {
        setState(() {
          _advice = null;
          _error = null;
          _loading = false;
        });
      }
      return;
    }
    final requestId = ++_loadRequestId;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        // Remove old advice immediately so it cannot be mistaken for fresh data.
        _advice = null;
      });
    }
    try {
      // Match General Planting Recommendation's current-weather inputs and
      // consume its result directly; no recommendation is calculated here.
      final current = Map<String, dynamic>.from(
        await ApiClient.instance.get(
          '/climate/current-weather',
          query: {'farm_id': farm.id},
        ) as Map,
      );
      final adviceQuery = <String, dynamic>{
        'farm_id': farm.id,
        'save_reading': false,
      };
      if (current['temperature_celsius'] != null &&
          current['humidity_percent'] != null &&
          current['rainfall_mm'] != null &&
          current['weather_condition'] != null &&
          current['weather_main'] != null) {
        adviceQuery.addAll({
          'current_temperature': current['temperature_celsius'],
          'current_humidity': current['humidity_percent'],
          'current_rainfall': current['rainfall_mm'],
          'current_condition': current['weather_condition'],
          'current_main': current['weather_main'],
        });
      }
      final result = await ApiClient.instance.get(
        '/climate/planting-advice',
        query: adviceQuery,
      );
      if (!mounted || requestId != _loadRequestId) return;
      setState(() => _advice = Map<String, dynamic>.from(result as Map));
    } on ApiException catch (e) {
      if (mounted && requestId == _loadRequestId) {
        setState(() => _error = e.message);
      }
    } catch (e) {
      if (mounted && requestId == _loadRequestId) {
        setState(() => _error = 'Unable to load planting advice.');
      }
    } finally {
      if (mounted && requestId == _loadRequestId) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _advice?['planting_status']?.toString() ?? 'Not available';
final lower = status.toLowerCase().trim();

final unsuitable =
    lower.contains('not suitable') || lower.contains('unsuitable');
final caution = lower.contains('caution');
final suitable = lower.contains('suitable') && !unsuitable;

final color = unsuitable
    ? const Color(0xFFD9534F)
    : caution
        ? const Color(0xFFE6A23C)
        : const Color(0xFF388E3C);

final image = unsuitable
    ? 'assets/images/not_suitable.png'
    : caution
        ? 'assets/images/caution.png'
        : suitable
            ? 'assets/images/suitable.png'
            : '';
    final reason = _advice?['reason']?.toString().trim() ?? '';
    final explanation = suitable
        ? 'The General Planting Recommendation is Suitable. Current weather conditions are favorable for planting.'
        : caution
        ? 'The General Planting Recommendation is Plant with Caution. Planting is possible, but the reported weather conditions need attention.'
        : unsuitable
        ? 'The General Planting Recommendation is Not Suitable. Current weather conditions are unfavorable for planting.'
        : 'The General Planting Recommendation result is not available.';
    final recommendations = suitable
        ? [
            'Proceed with field preparation and planting based on the current recommendation.',
            'Continue monitoring weather conditions and forecasts.',
          ]
        : caution
        ? [
            'Review the weather factors and reason reported with this recommendation before proceeding.',
            'Prepare appropriate field precautions and continue monitoring weather conditions.',
          ]
        : unsuitable
        ? [
            'Postpone planting until conditions become more favorable, as indicated by an updated recommendation.',
            'While waiting, prepare the field and monitor weather conditions for changes.',
          ]
        : <String>[];
    return Scaffold(
      drawer: cropWiseFeatureDrawerForPlatform(context),
      backgroundColor: !kIsWeb ? Colors.transparent : const Color(0xFFF3F8F4),
      appBar: AppBar(
        title: const Text('Decision Support'),
        backgroundColor: const Color(0xFF126536),
        elevation: 0,
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_error!),
                ),
              ),
            if (_store.selected == null)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('Select or add a farm to view planting advice.'),
                ),
              ),
            if (_advice != null) ...[
              Card(
                elevation: 2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      if (image.isNotEmpty)
  ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: SizedBox(
      width: double.infinity,
      height: 165,
      child: Image.asset(
        image,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Container(
          color: const Color(0xFFEAF7EC),
          alignment: Alignment.center,
          child: Icon(
            unsuitable
                ? Icons.thunderstorm_rounded
                : caution
                    ? Icons.cloudy_snowing
                    : Icons.wb_sunny_rounded,
            size: 76,
            color: color,
          ),
        ),
      ),
    ),
  )
else
  Icon(Icons.help_outline, size: 76, color: color),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Text(
                          status,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        explanation,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF174B2D),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (reason.isNotEmpty)
                        Text(
                          reason,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 14, height: 1.45),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Recommendations',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final recommendation in recommendations)
                        _recommendation(recommendation),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _recommendation(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.check_circle, color: Color(0xFF278044), size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 14))),
      ],
    ),
  );
}
