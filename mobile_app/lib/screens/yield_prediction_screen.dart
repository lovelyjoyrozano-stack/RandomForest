
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/farm_store.dart';
import '../widgets/navigation_sidebar.dart';

class YieldPredictionScreen extends StatefulWidget {
  const YieldPredictionScreen({super.key});

  @override
  State<YieldPredictionScreen> createState() =>
      _YieldPredictionScreenState();
}

class _YieldPredictionScreenState extends State<YieldPredictionScreen> {
  final FarmStore _farmStore = FarmStore.instance;

  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _prediction;
  int _requestId = 0;
  int? _lastFarmId;

  @override
  void initState() {
    super.initState();

    _lastFarmId = _farmStore.selected?.id;
    _farmStore.addListener(_onFarmChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadSavedPrediction();
    });
  }

  void _onFarmChanged() {
    if (!mounted) return;

    final currentFarmId = _farmStore.selected?.id;

    if (currentFarmId == _lastFarmId) return;

    _lastFarmId = currentFarmId;
    _requestId++;

    setState(() {
      _prediction = null;
      _error = null;
    });

    _loadSavedPrediction();
  }

  @override
  void dispose() {
    _farmStore.removeListener(_onFarmChanged);
    super.dispose();
  }

  // LOAD SAVED PREDICTION

  Future<void> _loadSavedPrediction() =>
      _requestPrediction(generate: false, generateIfMissing: true);

  Future<void> _predictYield() =>
      _requestPrediction(generate: true);

  Future<void> _requestPrediction({
    required bool generate,
    bool generateIfMissing = false,
  }) async {
    final request = ++_requestId;
    final farm = _farmStore.selected;

    if (farm == null) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _prediction = null;
        _error = 'Please register and select a farm first.';
      });
      return;
    }

    if (farm.areaHectares == null || farm.areaHectares! <= 0) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _prediction = null;
        _error = 'Please set the farm area in Registered Farms first.';
      });
      return;
    }

    if (!mounted) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = generate
          ? await ApiClient.instance.post(
              '/predictions/yield',
              body: {'farm_id': farm.id},
            )
          : await ApiClient.instance.get(
              '/predictions/yield',
              query: {'farm_id': farm.id},
            );

      if (!mounted || request != _requestId) return;

      if (result is! Map) {
        throw const FormatException(
          'Invalid yield prediction response from server.',
        );
      }

      setState(() {
        _prediction = Map<String, dynamic>.from(result);
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || request != _requestId) return;

      if (e.statusCode == 404 && !generate && generateIfMissing) {
        await _requestPrediction(generate: true);
        return;
      }

      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || request != _requestId) return;

      setState(() {
        _error = 'Unable to load yield prediction: $e';
        _loading = false;
      });

      debugPrint('Yield Prediction Error: $e');
    }
  }

  // NUMBER FORMATTERS

  String _formatNumber(dynamic value) {
    if (value == null) return '-';

    final number = double.tryParse(value.toString());
    if (number == null) return value.toString();

    return number.toStringAsFixed(1);
  }

  // DATE FORMATTER

  String _monthName(int month) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];

    return months[month - 1];
  }

  String _formatDate(dynamic value) {
    if (value == null || value.toString().isEmpty) {
      return 'Not available';
    }

    final parsed = DateTime.tryParse(value.toString());

    if (parsed == null) return 'Not available';

    return '${_monthName(parsed.month)} ${parsed.day}, ${parsed.year}';
  }

  // CARD COMPONENTS

  Widget _cardHeading(String title, IconData icon) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: const Color(0xFFE5F2D9),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                icon,
                color: const Color(0xFF087536),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF174D2B),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _detailRow(String label, String value, IconData icon) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Icon(
              icon,
              color: const Color(0xFF268444),
              size: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: Color(0xFF555365),
                  fontSize: 15,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: const TextStyle(
                  color: Color(0xFF174D2B),
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _informationCard({required Widget child}) => Container(
        padding: const EdgeInsets.all(22),
        decoration: _whiteCardDecoration(),
        child: child,
      );

  BoxDecoration _whiteCardDecoration() => BoxDecoration(
        color: Colors.white.withOpacity(0.97),
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x260B4524),
            blurRadius: 18,
            offset: Offset(0, 7),
          ),
        ],
      );

  // PREDICTION CARDS

  Widget _predictionCard() {
    final result = _prediction;

    if (result == null) return const SizedBox.shrink();

    final crop = result['crop_type']?.toString() ?? 'Other';

    Widget card(
      String title,
      IconData icon,
      List<Widget> children,
    ) {
      return _informationCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _cardHeading(title, icon),
            ...children,
          ],
        ),
      );
    }

    // PREDICTION SUMMARY

    final summaryCard = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          colors: [
            Color(0xFFDFF2D5),
            Colors.white,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x260B4524),
            blurRadius: 18,
            offset: Offset(0, 7),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardHeading('Prediction Summary', Icons.grass),
          const Text(
            'Total Estimated Crop Yield',
            style: TextStyle(
              color: Color(0xFF17652F),
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '${_formatNumber(result['predicted_total_sacks'])} sacks',
              style: const TextStyle(
                fontSize: 42,
                fontWeight: FontWeight.w800,
                color: Color(0xFF123F24),
                height: 1.1,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 9,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFFDDF1CC),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Text(
              'Average Predicted Yield: '
              '${_formatNumber(result['predicted_sacks_per_hectare'])} '
              'sacks per hectare',
              style: const TextStyle(
                color: Color(0xFF174D2B),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    // HARVEST INFORMATION

    final harvestCard = card(
      'Farm Information',
      Icons.agriculture_outlined,
      [
        _detailRow(
          'Crop',
          crop,
          Icons.grass,
        ),
        const Divider(height: 1),
        _detailRow(
          'Farm Area',
          '${_formatNumber(result['area_hectares'])} hectares',
          Icons.landscape_outlined,
        ),
        const Divider(height: 1),
        _detailRow(
          'Planting Date',
          _formatDate(result['planting_date']),
          Icons.calendar_today_outlined,
        ),
        const Divider(height: 1),
        _detailRow(
          'Predicted Yield per Hectare',
          '${_formatNumber(result['predicted_sacks_per_hectare'])} '
              'sacks per hectare',
          Icons.trending_up,
        ),
        const Divider(height: 1),
        _detailRow(
          'Total Estimated Yield',
          '${_formatNumber(result['predicted_total_sacks'])} sacks',
          Icons.inventory_2_outlined,
        ),
      ],
    );

    // RESPONSIVE LAYOUT

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        summaryCard,
        const SizedBox(height: 18),
        harvestCard,
      ],
    );
  }

  // MAIN SCREEN

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: cropWiseFeatureDrawerForPlatform(context),
      backgroundColor: !kIsWeb
          ? Colors.transparent
          : const Color(0xFFF5F8F3),
      appBar: AppBar(
        title: const Text('Crop Yield Prediction'),
        backgroundColor: const Color(0xFF347A45),
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Generate a new prediction',
            onPressed: _loading ? null : _predictYield,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            !kIsWeb
                ? 'assets/images/dashboard_field.png'
                : 'assets/images/rice_field.png',
            fit: BoxFit.cover,
            alignment: Alignment.center,
          ),
          SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Automatic Yield Prediction',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF234B30),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Your crop yield prediction uses the crop type, farm area, '
                  'and planting date from your selected registered farm. '
                  'The Random Forest model is trained using actual saved '
                  'Productivity History records.',
                  style: TextStyle(
                    color: Colors.black54,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 20),

                // LOADING

                if (_loading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(28),
                      child: Column(
                        children: [
                          CircularProgressIndicator(
                            color: Color(0xFF347A45),
                          ),
                          SizedBox(height: 14),
                          Text(
                            'Checking saved prediction or generating '
                            'a new Random Forest prediction...',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0xFF347A45),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // ERROR MESSAGE

                if (_error != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFEBEE),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.error_outline,
                          color: Colors.red,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              color: Colors.red,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // PREDICTION

                _predictionCard(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
