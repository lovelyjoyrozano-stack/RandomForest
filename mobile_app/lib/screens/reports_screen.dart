

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../core/api_client.dart';
import '../core/farm_store.dart';
import '../core/format.dart';
import '../widgets/common.dart';
import '../widgets/navigation_sidebar.dart';
import 'dart:math' as math;

// GREEN THEME
const Color forestGreen = Color(0xFF07502D);
const Color darkGreen = Color(0xFF064326);
const Color primaryGreen = Color(0xFF16813A);
const Color lightGreen = Color(0xFFEAF5E8);
const Color pageBackground = Color(0xFFF7FAF7);

class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  Widget build(BuildContext context) {
    final store = FarmStore.instance;
    final compact = MediaQuery.sizeOf(context).width < 600;

    return DefaultTabController(
      length: 3,
      initialIndex: initialTab.clamp(0, 2).toInt(),
      child: Scaffold(
      drawer: cropWiseFeatureDrawerForPlatform(context),
        backgroundColor: !kIsWeb ? Colors.transparent : pageBackground,
        appBar: AppBar(
          automaticallyImplyLeading: true,
          toolbarHeight: compact ? 56 : 82,
          elevation: 0,
          foregroundColor: Colors.white,
          flexibleSpace: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xFF278B43),
                  Color(0xFF07552E),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          title: compact
              ? const Text('Record History')
              : const Row(
                  children: [
                    Icon(Icons.cloud_queue_rounded, size: 37),
                    SizedBox(width: 18),
                    SizedBox(
                      height: 42,
                      child: VerticalDivider(
                        color: Colors.white54,
                        thickness: 2,
                      ),
                    ),
                    SizedBox(width: 18),
                    Expanded(
                      child: Text(
                        'Weather & Productivity Record History',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
          bottom: PreferredSize(
            preferredSize: Size.fromHeight(compact ? 58 : 76),
            child: Container(
              color: const Color(0xFFF0F6F0),
              padding: EdgeInsets.fromLTRB(compact ? 8 : 24, compact ? 4 : 9, compact ? 8 : 24, 0),
              child: TabBar(
                isScrollable: compact,
                tabAlignment: compact ? TabAlignment.start : TabAlignment.fill,
                indicatorSize: TabBarIndicatorSize.tab,
                indicator: const BoxDecoration(
                  color: Colors.white,
                  border: Border(
                    top: BorderSide(color: primaryGreen, width: 1.5),
                    left: BorderSide(color: primaryGreen, width: 1.5),
                    right: BorderSide(color: primaryGreen, width: 1.5),
                    bottom: BorderSide(color: primaryGreen, width: 4),
                  ),
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(14),
                  ),
                ),
                dividerColor: const Color(0xFFDCE8DD),
                labelColor: forestGreen,
                unselectedLabelColor: Colors.grey.shade600,
                labelStyle: TextStyle(
                  fontSize: compact ? 12 : 16,
                  fontWeight: FontWeight.bold,
                ),
                tabs: const [
                  Tab(
                    height: 52,
                    icon: Icon(Icons.agriculture_rounded, size: 22),
                    text: 'Weather History',
                  ),
                  Tab(
                    height: 52,
                    icon: Icon(Icons.insert_chart_rounded, size: 22),
                    text: 'Productivity History',
                  ),
                  Tab(
                    height: 52,
                    icon: Icon(Icons.insights_rounded, size: 22),
                    text: 'Yield Prediction History',

                  ),
                ],
              ),
            ),
          ),
        ),
       body: Stack(
  children: [
    // BACKGROUND IMAGE
    Positioned.fill(
  child: Image.asset(
     'assets/images/weather&crop_productivity_record_history.png',
    fit: BoxFit.cover,
    errorBuilder: (_, _, _) => Container(
      color: pageBackground,
    ),
  ),
),


    

    // ORIGINAL CONTENT
    ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final farm = store.selected;

        if (farm == null) {
          return const Center(
            child: Text('Register a farm first.'),
          );
        }

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
              child: FarmSelectorBar(store: store),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: TabBarView(
                key: ValueKey(farm.id),
                children: [
                  _WeatherHistoryTab(
                    farmId: farm.id,
                    location: farm.location,
                  ),
                  _ProductivityHistoryTab(
                    farmId: farm.id,
                  ),
                  _YieldPredictionHistoryTab(
      farmId: farm.id,
    ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}


// ==========================================
// WEATHER HISTORY
// ==========================================

class _WeatherHistoryTab extends StatefulWidget {
  final int farmId;
  final String location;

  const _WeatherHistoryTab({
    required this.farmId,
    required this.location,
  });

  @override
  State<_WeatherHistoryTab> createState() =>
      _WeatherHistoryTabState();
}

class _WeatherHistoryTabState extends State<_WeatherHistoryTab> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _records = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = await ApiClient.instance.get(
        '/climate/history',
        query: {
          'farm_id': widget.farmId,
          'limit': 365,
        },
      );

      final list = (result as Map)['readings'] as List? ?? [];

      if (mounted) {
        setState(() {
          _records = list
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _deleteRecord(Map<String, dynamic> record) async {
    if (!await _confirmHistoryDelete(context)) return;
    try {
      await ApiClient.instance.delete('/climate/history/${record['reading_id']}');
      if (!mounted) return;
      await _load();
      if (mounted) _showHistoryMessage(context, 'Weather record deleted.');
    } on ApiException catch (e) {
      if (mounted) _showHistoryMessage(context, e.message);
    } catch (_) {
      if (mounted) _showHistoryMessage(context, 'Could not delete this history record. Please try again.');
    }
  }

  Future<void> _deleteAllRecords() async {
    if (!await _confirmDeleteAllHistory(context, 'weather') || !mounted) return;
    try {
      final result = await ApiClient.instance.delete(
        '/climate/history/farm/${widget.farmId}',
      );
      if (!mounted) return;
      final count = _historyDeletedCount(result);
      await _load();
      if (mounted) _showHistoryMessage(context, 'Deleted $count weather record${count == 1 ? '' : 's'}.');
    } on ApiException catch (e) {
      if (mounted) _showHistoryMessage(context, e.message);
    } catch (_) {
      if (mounted) _showHistoryMessage(context, 'Could not delete weather history. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(
          color: primaryGreen,
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      color: primaryGreen,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          if (_error != null)
            ErrorBanner(_error!, onRetry: _load),

          if (_records.isNotEmpty)
            _deleteAllHistoryAction(onPressed: _deleteAllRecords),

          if (_records.isEmpty && _error == null)
            const _EmptyHistory(
              icon: Icons.cloud_off_rounded,
              message: 'No weather records found',
            ),

          for (final r in _records)
            _WeatherRecordCard(
              record: r,
              location: widget.location,
              onDelete: () => _deleteRecord(r),
            ),
        ],
      ),
    );
  }
}

class _WeatherRecordCard extends StatelessWidget {
  final Map<String, dynamic> record;
  final String location;
  final VoidCallback onDelete;

  const _WeatherRecordCard({
    required this.record,
    required this.location,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(25),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFFF0F8EF),
            Color(0xFFE5F2E3),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFFD5E8D4),
        ),
        boxShadow: [
          BoxShadow(
            color: forestGreen.withOpacity(0.08),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 650;
          final recordLocation = record['farm_location']?.toString().trim();
          final displayLocation = recordLocation?.isNotEmpty == true
              ? recordLocation!
              : location;

          final metrics = Column(
            children: [
              _WeatherMetric(
                icon: Icons.thermostat_rounded,
                label: 'Temperature',
                value: record['temperature'] == null
                    ? 'Not available'
                    : '${num1(record['temperature'])} °C',
              ),
              _WeatherMetric(
                icon: Icons.water_drop_rounded,
                label: 'Humidity',
                value: record['humidity'] == null
                    ? 'Not available'
                    : '${num1(record['humidity'])} %',
              ),
              _WeatherMetric(
                icon: Icons.cloudy_snowing,
                label: 'Rainfall',
                value: record['rainfall'] == null
                    ? 'Not available'
                    : '${num1(record['rainfall'])} mm',
              ),
              _WeatherMetric(
                icon: Icons.air_rounded,
                label: 'Wind Speed',
                value: record['wind_speed_ms'] == null
                    ? 'Not available'
                    : '${num1(record['wind_speed_ms'])} m/s',
              ),
              _WeatherMetric(
                icon: Icons.cloud_queue_rounded,
                label: 'Condition',
                value: '${record['weather_condition'] ?? 'Unknown'}',
              ),
              _WeatherMetric(
                icon: Icons.umbrella_rounded,
                label: 'Rain probability',
                value: '${record['rain_probability'] ?? 'â€”'} %',
              ),
              _WeatherMetric(
                icon: Icons.calendar_month_rounded,
                label: 'Date recorded',
                value: _weatherRecordDate(record['created_at']),
              ),
            ],
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.location_on_rounded,
                    color: primaryGreen,
                    size: 29,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      displayLocation,
                      style: const TextStyle(
                        color: darkGreen,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Delete record',
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline_rounded, color: primaryGreen),
                  ),
                  if (!compact)
                    const Icon(
                      Icons.wb_cloudy_rounded,
                      color: Color(0xFF9ACB88),
                      size: 55,
                    ),
                ],
              ),
              const SizedBox(height: 17),
              if (compact)
                metrics
              else
                Row(
                  children: [
                    Expanded(
                      flex: 7,
                      child: metrics,
                    ),
                    Container(
                      width: 1,
                      height: 230,
                      margin: const EdgeInsets.symmetric(
                        horizontal: 25,
                      ),
                      color: const Color(0xFFB8D9BC),
                    ),
                    const Expanded(
                      flex: 3,
                      child: SizedBox(
                        height: 230,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Icon(
                                Icons.landscape_rounded,
                                color: Color(0xFFB4D8A8),
                                size: 130,
                              ),
                            ),
                            Icon(
                              Icons.wb_cloudy_rounded,
                              color: Colors.white,
                              size: 100,
                            ),
                            Positioned(
                              top: 12,
                              right: 20,
                              child: Icon(
                                Icons.wb_sunny_rounded,
                                color: Color(0xFFFFC928),
                                size: 55,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

class _WeatherMetric extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _WeatherMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            icon,
            color: primaryGreen,
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: const TextStyle(
                color: Color(0xFF405C4C),
                fontSize: 15,
              ),
            ),
          ),
          Expanded(
            flex: 5,
            child: Text(
              value,
              style: const TextStyle(
                color: Color(0xFF17251E),
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// PRODUCTIVITY HISTORY
// ==========================================

class _ProductivityHistoryTab extends StatefulWidget {
  final int farmId;

  const _ProductivityHistoryTab({
    required this.farmId,
  });

  @override
  State<_ProductivityHistoryTab> createState() =>
      _ProductivityHistoryTabState();
}

class _ProductivityHistoryTabState
    extends State<_ProductivityHistoryTab> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _records = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = await ApiClient.instance.get(
        '/productivity/records',
        query: {
          'farm_id': widget.farmId,
          'limit': 500,
        },
      );

      final list = (result as Map)['records'] as List? ?? [];

      if (mounted) {
        setState(() {
          _records = list
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _deleteRecord(Map<String, dynamic> record) async {
    if (!await _confirmHistoryDelete(context)) return;
    try {
      await ApiClient.instance.delete('/productivity/records/${record['record_id']}');
      if (!mounted) return;
      await _load();
      if (mounted) _showHistoryMessage(context, 'Productivity record deleted.');
    } on ApiException catch (e) {
      if (mounted) _showHistoryMessage(context, e.message);
    } catch (_) {
      if (mounted) _showHistoryMessage(context, 'Could not delete this history record. Please try again.');
    }
  }

  Future<void> _deleteAllRecords() async {
    if (!await _confirmDeleteAllHistory(context, 'productivity') || !mounted) return;
    try {
      final result = await ApiClient.instance.delete(
        '/productivity/records/farm/${widget.farmId}',
      );
      if (!mounted) return;
      final count = _historyDeletedCount(result);
      await _load();
      if (mounted) _showHistoryMessage(context, 'Deleted $count productivity record${count == 1 ? '' : 's'}.');
    } on ApiException catch (e) {
      if (mounted) _showHistoryMessage(context, e.message);
    } catch (_) {
      if (mounted) _showHistoryMessage(context, 'Could not delete productivity history. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(
          color: primaryGreen,
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      color: primaryGreen,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          if (_error != null)
            ErrorBanner(_error!, onRetry: _load),

          if (_records.isNotEmpty)
            _deleteAllHistoryAction(onPressed: _deleteAllRecords),

          if (_records.isEmpty && _error == null)
            const _EmptyHistory(
              icon: Icons.grass_rounded,
              message: 'No productivity records found',
            ),

          for (final r in _records)
            _ProductivityRecordCard(record: r, onDelete: () => _deleteRecord(r)),
        ],
      ),
    );
  }
}
// ==========================================
// YIELD PREDICTION HISTORY
// ==========================================

class _YieldPredictionHistoryTab extends StatefulWidget {
  final int farmId;

  const _YieldPredictionHistoryTab({
    required this.farmId,
  });

  @override
  State<_YieldPredictionHistoryTab> createState() =>
      _YieldPredictionHistoryTabState();
}

class _YieldPredictionHistoryTabState
    extends State<_YieldPredictionHistoryTab> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _records = [];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void didUpdateWidget(covariant _YieldPredictionHistoryTab oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.farmId != widget.farmId) {
      _loadHistory();
    }
  }

  Future<void> _loadHistory() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final response = await ApiClient.instance.get(
        '/predictions/history',
        query: {
          'farm_id': widget.farmId,
        },
      );

      if (!mounted) return;

      setState(() {
        _records = (response as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;

      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _error = 'Failed to load yield prediction history.';
        _loading = false;
      });
    }
  }

  Future<void> _deleteRecord(Map<String, dynamic> record) async {
    if (!await _confirmHistoryDelete(context)) return;
    try {
      await ApiClient.instance.delete('/predictions/history/${record['prediction_id']}');
      if (!mounted) return;
      await _loadHistory();
      if (mounted) _showHistoryMessage(context, 'Yield prediction record deleted.');
    } on ApiException catch (e) {
      if (mounted) _showHistoryMessage(context, e.message);
    } catch (_) {
      if (mounted) _showHistoryMessage(context, 'Could not delete this history record. Please try again.');
    }
  }

  Future<void> _deleteAllRecords() async {
    if (!await _confirmDeleteAllHistory(context, 'yield prediction') || !mounted) return;
    try {
      final result = await ApiClient.instance.delete(
        '/predictions/history/farm/${widget.farmId}',
      );
      if (!mounted) return;
      final count = _historyDeletedCount(result);
      await _loadHistory();
      if (mounted) _showHistoryMessage(context, 'Deleted $count yield prediction record${count == 1 ? '' : 's'}.');
    } on ApiException catch (e) {
      if (mounted) _showHistoryMessage(context, e.message);
    } catch (_) {
      if (mounted) _showHistoryMessage(context, 'Could not delete yield history. Please try again.');
    }
  }

  Widget _metric(String label, String value, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(
            icon,
            color: primaryGreen,
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: Color(0xFF405C4C),
                fontSize: 14,
              ),
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                color: Color(0xFF17251E),
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _predictionCard(Map<String, dynamic> record) {
    final profit = record['projected_profit'];

    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFFF0F8EF),
            Color(0xFFE5F2E3),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFFD5E8D4),
        ),
        boxShadow: [
          BoxShadow(
            color: forestGreen.withOpacity(0.08),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 55,
                height: 55,
                decoration: BoxDecoration(
                  color: const Color(0xFFD9EED5),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Icon(
                  Icons.agriculture_rounded,
                  color: primaryGreen,
                  size: 32,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${record['crop_type'] ?? 'Unknown Crop'}',
                      style: const TextStyle(
                        color: darkGreen,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'Prediction #${record['prediction_id'] ?? 'â€”'}',
                      style: const TextStyle(
                        color: Colors.grey,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Delete record',
                onPressed: () => _deleteRecord(record),
                icon: const Icon(Icons.delete_outline_rounded, color: primaryGreen),
              ),
            ],
          ),

          const SizedBox(height: 20),

          _metric(
            'Farm Area',
            '${record['area_hectares'] ?? 'â€”'} hectares',
            Icons.landscape_rounded,
          ),
                    _metric(
            'Planting Date',
            record['planting_date']?.toString() ?? 'Not available',
            Icons.calendar_today_rounded,
          ),

          

          _metric(
            'Predicted Yield / Hectare',
            '${record['predicted_sacks_per_hectare'] ?? 'â€”'} sacks',
            Icons.grass_rounded,
          ),

          _metric(
            'Predicted Total Yield',
            '${record['predicted_total_sacks'] ?? 'â€”'} sacks',
            Icons.inventory_2_rounded,
          ),

          if (profit != null) ...[
            const Divider(height: 25),

            _metric(
              'Projected Profit',
              'â‚±${_toDouble(profit).toStringAsFixed(2)}',
              Icons.payments_rounded,
            ),
          ],

          const SizedBox(height: 12),

          Text(
            'Saved: ${_date(record['created_at'])}',
            style: const TextStyle(
              color: Colors.grey,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(
          color: primaryGreen,
        ),
      );
    }

    if (_error != null) {
      return RefreshIndicator(
        onRefresh: _loadHistory,
        color: primaryGreen,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          children: [
            ErrorBanner(
              _error!,
              onRetry: _loadHistory,
            ),
          ],
        ),
      );
    }

    if (_records.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: const [
          _EmptyHistory(
            icon: Icons.insights_rounded,
            message: 'No yield prediction history found.',
          ),
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: _loadHistory,
      color: primaryGreen,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          if (_records.isNotEmpty)
            _deleteAllHistoryAction(onPressed: _deleteAllRecords),
          for (final record in _records)
            _predictionCard(record),
        ],
      ),
    );
  }
}
// ==========================================
// PRODUCTIVITY RECORD CARD
// ==========================================

class _ProductivityRecordCard extends StatelessWidget {
  final Map<String, dynamic> record;
  final VoidCallback onDelete;

  const _ProductivityRecordCard({
    required this.record,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final profit = _toDouble(record['estimated_profit']);
    final isProfit = profit >= 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(21),
        border: Border.all(
          color: const Color(0xFFD5E8D4),
        ),
        boxShadow: [
          BoxShadow(
            color: forestGreen.withOpacity(0.08),
            blurRadius: 13,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // SECTION TITLE
          Row(
            children: [
              const Icon(
                Icons.spa_rounded,
                color: primaryGreen,
                size: 32,
              ),
              const SizedBox(width: 12),
              const Text(
                'Productivity Records',
                style: TextStyle(
                  color: darkGreen,
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Divider(
                  color: Color(0xFFB8D8B7),
                ),
              ),
              IconButton(
                tooltip: 'Delete record',
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline_rounded, color: primaryGreen),
              ),
            ],
          ),

          const SizedBox(height: 20),

          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 760;

              final details = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // CROP NAME AND DATE
                  Row(
                    children: [
                      Container(
                        width: 88,
                        height: 88,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE0F2D9),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: const Icon(
                          Icons.grass_rounded,
                          color: primaryGreen,
                          size: 55,
                        ),
                      ),
                      const SizedBox(width: 17),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${record['crop_name'] ?? 'Crop'}',
                              style: const TextStyle(
                                color: darkGreen,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 9),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE7F4E3),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(
                                'Date Recorded: ${_date(record['created_at'])}',
                                style: const TextStyle(
                                  color: darkGreen,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  _ProductivityMetrics(
                    record: record,
                    compact: compact,
                  ),
                ],
              );

              final profitPanel = _ProfitPanel(
                value: peso(record['estimated_profit']),
                isProfit: isProfit,
              );

              if (compact) {
                return Column(
                  children: [
                    details,
                    const SizedBox(height: 20),
                    profitPanel,
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    flex: 6,
                    child: details,
                  ),
                  const SizedBox(width: 22),
                  Expanded(
                    flex: 3,
                    child: profitPanel,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

// ==========================================
// PRODUCTIVITY METRICS
// ==========================================

class _ProductivityMetrics extends StatelessWidget {
  final Map<String, dynamic> record;
  final bool compact;

  const _ProductivityMetrics({
    required this.record,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final items = [
      _MetricData(
        Icons.calendar_today_rounded,
        'Planting Date',
        _dateOnly(record['planting_date']),
      ),
      _MetricData(
        Icons.event_available_rounded,
        'Harvest Date',
        _dateOnly(record['harvest_date']),
      ),
      _MetricData(
        Icons.grass_rounded,
        'Harvested Quantity',
        '${record['harvested_sacks'] ?? '—'} sacks',
      ),
      _MetricData(
        Icons.shopping_cart_rounded,
        'Sold Quantity',
        '${record['sold_sacks'] ?? '—'} sacks',
      ),
      _MetricData(
        Icons.payments_rounded,
        'Total Income / Sales',
        peso(record['total_sales']),
      ),
      _MetricData(
        Icons.receipt_long_rounded,
        'Expenses',
        peso(record['production_cost']),
      ),
    ];

    if (compact) {
      return Column(
        children: [
          for (final item in items)
            _ProductivityMetric(
              icon: item.icon,
              label: item.label,
              value: item.value,
            ),
        ],
      );
    }

    return IntrinsicHeight(
      child: Row(
        children: [
          Expanded(
            child: Column(
              children: [
                for (final item in items.take(3))
                  _ProductivityMetric(
                    icon: item.icon,
                    label: item.label,
                    value: item.value,
                  ),
              ],
            ),
          ),
          Container(
            width: 1,
            margin: const EdgeInsets.symmetric(horizontal: 15),
            color: const Color(0xFFB8D8B7),
          ),
          Expanded(
            child: Column(
              children: [
                for (final item in items.skip(3))
                  _ProductivityMetric(
                    icon: item.icon,
                    label: item.label,
                    value: item.value,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricData {
  final IconData icon;
  final String label;
  final String value;

  const _MetricData(this.icon, this.label, this.value);
}

class _ProductivityMetric extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _ProductivityMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 45,
            height: 45,
            decoration: const BoxDecoration(
              color: Color(0xFFEDF7E9),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: primaryGreen,
              size: 25,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xFF52665B),
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  style: const TextStyle(
                    color: Color(0xFF17251E),
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// NET PROFIT / LOSS PANEL
// ==========================================

class _ProfitPanel extends StatelessWidget {
  final String value;
  final bool isProfit;

  const _ProfitPanel({
    required this.value,
    required this.isProfit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(
        minHeight: 260,
      ),
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFFEDF8E9),
            Color(0xFFDFF0D9),
          ],
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 78,
            height: 78,
            decoration: const BoxDecoration(
              color: primaryGreen,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.trending_up_rounded,
              color: Colors.white,
              size: 45,
            ),
          ),

          const SizedBox(height: 14),

          Text(
            isProfit ? 'Net Profit' : 'Net Loss',
            style: const TextStyle(
              color: primaryGreen,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),

          const SizedBox(height: 5),

          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: const TextStyle(
                color: darkGreen,
                fontSize: 34,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),

          const SizedBox(height: 13),

          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 13,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              color: isProfit
                  ? const Color(0xFFD1EBCB)
                  : const Color(0xFFF8DEDE),
              borderRadius: BorderRadius.circular(30),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isProfit
                      ? Icons.check_circle
                      : Icons.warning_rounded,
                  color: isProfit
                      ? darkGreen
                      : Colors.red.shade800,
                  size: 18,
                ),
                const SizedBox(width: 7),
                Text(
                  isProfit
                      ? 'Profitable Record'
                      : 'Loss Record',
                  style: TextStyle(
                    color: isProfit
                        ? darkGreen
                        : Colors.red.shade800,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// EMPTY HISTORY
// ==========================================

class _EmptyHistory extends StatelessWidget {
  final IconData icon;
  final String message;

  const _EmptyHistory({
    required this.icon,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(35),
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFDCE9DD),
        ),
      ),
      child: Column(
        children: [
          Icon(
            icon,
            size: 45,
            color: const Color(0xFF83B889),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF64756A),
              fontSize: 15,
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// DATE FORMAT
// ==========================================
String _dateOnly(dynamic value) {
  if (value == null || value.toString().trim().isEmpty) {
    return 'Not available';
  }

  final date = value.toString().trim();

  if (date.length >= 10) {
    return date.substring(0, 10);
  }

  return date;
}

double _toDouble(dynamic value) {
  if (value == null) return 0;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString()) ?? 0;
}

String _date(dynamic value) {
  if (value == null || value.toString().isEmpty) {
    return 'Not available';
  }

  var timestamp = value.toString().replaceFirst(' ', 'T');
  if (!RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(timestamp)) {
    timestamp = '${timestamp}Z';
  }
  final utc = DateTime.tryParse(timestamp)?.toUtc();
  if (utc == null) return value.toString();
  final manila = utc.add(const Duration(hours: 8));

  return '${manila.year}-'
      '${manila.month.toString().padLeft(2, '0')}-'
      '${manila.day.toString().padLeft(2, '0')} '
      '${manila.hour.toString().padLeft(2, '0')}:'
      '${manila.minute.toString().padLeft(2, '0')}';
}

String _weatherRecordDate(dynamic value) {
  if (value == null || value.toString().isEmpty) return 'Not available';

  var timestamp = value.toString().replaceFirst(' ', 'T');
  if (!RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(timestamp)) {
    timestamp = '${timestamp}Z';
  }
  final utc = DateTime.tryParse(timestamp)?.toUtc();
  if (utc == null) return value.toString();

  final manila = utc.add(const Duration(hours: 8));
  return '${manila.year}-'
      '${manila.month.toString().padLeft(2, '0')}-'
      '${manila.day.toString().padLeft(2, '0')} '
      '${manila.hour.toString().padLeft(2, '0')}:'
      '${manila.minute.toString().padLeft(2, '0')}';
}

Future<bool> _confirmHistoryDelete(BuildContext context) async {
  return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Delete history record?'),
          content: const Text(
            'Are you sure you want to delete this history record?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ) ??
      false;
}

Future<bool> _confirmDeleteAllHistory(
  BuildContext context,
  String section,
) async {
  return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Delete all $section history?'),
          content: Text(
            'Are you sure you want to permanently delete all $section history records for this farm?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
              child: const Text('Delete All'),
            ),
          ],
        ),
      ) ??
      false;
}

Widget _deleteAllHistoryAction({required VoidCallback onPressed}) {
  return Align(
    alignment: Alignment.centerRight,
    child: TextButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.delete_sweep_outlined),
      label: const Text('Delete All'),
      style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
    ),
  );
}

int _historyDeletedCount(dynamic result) {
  if (result is Map && result['deleted_count'] is num) {
    return (result['deleted_count'] as num).toInt();
  }
  return 0;
}

void _showHistoryMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
