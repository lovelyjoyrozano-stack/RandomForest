
import 'package:flutter/material.dart';

import 'climate_screen.dart';
import 'productivity_screen.dart';
import 'yield_prediction_screen.dart';

class MobileWeatherSection extends StatelessWidget {
  const MobileWeatherSection({
    super.key,
    required this.isActive,
  });

  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return ClimateScreen(
      isActive: isActive,
      mobileSection: null,
    );
  }
}

class MobileProductivitySection extends StatelessWidget {
  const MobileProductivitySection({super.key});

  @override
  Widget build(BuildContext context) {
    return const ProductivityScreen();
  }
}

class MobileYieldSection extends StatelessWidget {
  const MobileYieldSection({super.key});

  @override
  Widget build(BuildContext context) {
    return const YieldPredictionScreen();
  }
}
