import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:mobile_app/screens/decision_support_screen.dart';

import '../core/farm_store.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/mobile_bottom_navigation.dart';
import '../widgets/navigation_sidebar.dart';
import 'climate_screen.dart';
import 'farms_screen.dart';
import 'login_screen.dart';
import 'mobile_feature_sections.dart';
import 'productivity_screen.dart';
import 'reports_screen.dart';
import 'profile_screen.dart';
import 'yield_prediction_screen.dart';
import 'welcome_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final FarmStore store = FarmStore.instance;
  final GlobalKey<ClimateScreenState> _climateScreenKey =
      GlobalKey<ClimateScreenState>();

  static const Color _sidebar = Color(0xFF0F3D2A);
  static const Color _pageBg = Color(0xFFF1F6F0);
  static const Color _darkGreen = Color(0xFF124B30);
  static const Color _mutedText = Color(0xFF7D9684);

  // Desktop sidebar order: Dashboard, Climate, Productivity, Yield, Records.
  static const int _dashboardPage = 0;
  static const int _climatePage = 1;
  static const int _productivityPage = 2;
  static const int _yieldPage = 3;
  static const int _recordsPage = 4;

  int _selectedIndex = 0;
  int _mobileSelectedIndex = 0;

  @override
  void initState() {
    super.initState();
    CropWiseNavigation.onNavigate = _navigateFromFeature;
    store.load();
  }

  void _navigateFromFeature(
    BuildContext featureContext,
    CropWiseDestination destination,
  ) {
    if (destination == CropWiseDestination.logout) {
      _logout();
      return;
    }

    if (destination == CropWiseDestination.dashboard) {
      Navigator.of(featureContext).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const DashboardScreen()),
        (_) => false,
      );
      return;
    }

    final screen = switch (destination) {
      CropWiseDestination.dashboard => const DashboardScreen(),
      CropWiseDestination.climate => const ClimateScreen(),
      CropWiseDestination.productivity => const ProductivityScreen(),
      CropWiseDestination.cropYield => const YieldPredictionScreen(),
      CropWiseDestination.records => const ReportsScreen(),
      CropWiseDestination.logout => const DashboardScreen(),
    };
    Navigator.of(featureContext).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => screen),
    );
  }

  Future<void> _logout() async {
    await Session.instance.signOut();
    store.clear();

    if (!mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => isCropWiseMobilePlatform
            ? const WelcomeScreen()
            : const LoginScreen(),
      ),
      (_) => false,
    );
  }
  void _openFeatureCard(_CardData data) {
  if (isCropWiseMobilePlatform && data.mobileIndex != null) {
    setState(() {
      _mobileSelectedIndex = data.mobileIndex!;
    });
    return;
  }

  _open(data.screen);
}

  void _open(Widget screen) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
  }

  void _selectPage(int index, {bool inDrawer = false}) {
    if (index < _dashboardPage || index > _recordsPage) return;

    if (inDrawer) {
      Navigator.pop(context);
    }

    if (!mounted) return;

    // Crop Yield has no bottom navigation destination. Keep it as the
    // existing pushed screen on mobile; the drawer itself has already closed.
    if (inDrawer && index == _yieldPage) {
      _open(const YieldPredictionScreen());
      return;
    }

    setState(() {
      if (inDrawer) {
        _mobileSelectedIndex = switch (index) {
          _dashboardPage => 0,
          _climatePage => 1,
          _productivityPage => 2,
          _recordsPage => 5,
          _ => _mobileSelectedIndex,
        };
      } else {
        _selectedIndex = index;
      }
    });
    if (index == _climatePage) _loadClimateWhenSelected();
  }

  void _loadClimateWhenSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _climateScreenKey.currentState?.loadAndSaveOnOpen();
    });
  }

  void _selectSidebarDestination(
    CropWiseDestination destination, {
    required bool inDrawer,
  }) {
    switch (destination) {
      case CropWiseDestination.dashboard:
        _selectPage(_dashboardPage, inDrawer: inDrawer);
        return;
      case CropWiseDestination.climate:
        _selectPage(_climatePage, inDrawer: inDrawer);
        return;
      case CropWiseDestination.productivity:
        _selectPage(_productivityPage, inDrawer: inDrawer);
        return;
      case CropWiseDestination.cropYield:
        _selectPage(_yieldPage, inDrawer: inDrawer);
        return;
      case CropWiseDestination.records:
        _selectPage(_recordsPage, inDrawer: inDrawer);
        return;
      case CropWiseDestination.logout:
        _logout();
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 800;

        if (isWide) {
          return Scaffold(
            backgroundColor: _pageBg,
            body: SizedBox.expand(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 250,
                    child: _buildSidebar(),
                  ),
                  Expanded(
                    child: IndexedStack(
                      index: _selectedIndex,
                      children: [
                        _buildDesktopMain(),
                        ClimateScreen(
                          key: _climateScreenKey,
                          isActive: _selectedIndex == _climatePage,
                        ),
                        const ProductivityScreen(),
                        const YieldPredictionScreen(),
                        const ReportsScreen(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        if (isCropWiseMobilePlatform) {
          return _buildMobileNavigationDashboard();
        }

        return Scaffold(
          backgroundColor: _pageBg,
          appBar: _mobileSelectedIndex == 0
              ? AppBar(
                  backgroundColor: _pageBg,
                  foregroundColor: _darkGreen,
                  title: const Text('CropWise'),
                )
              : null,
          drawer: isCropWiseMobilePlatform
              ? null
              : Drawer(
                  backgroundColor: _sidebar,
                  child: SafeArea(
                    child: _buildSidebar(inDrawer: true),
                  ),
                ),
          body: IndexedStack(
  index: _mobileSelectedIndex,
  children: [
    _buildMobileMain(),
    ClimateScreen(
      key: _climateScreenKey,
      isActive: _mobileSelectedIndex == 1,
    ),
    const ProductivityScreen(),
    const YieldPredictionScreen(), // Yield
    const DecisionSupportScreen(), // Advice
    const FarmsScreen(),
    const ReportsScreen(), // Records
    ProfileScreen(
  onLogout: _logout,
  isActive: _mobileSelectedIndex == 7,
),
  ],
),
          
          bottomNavigationBar: NavigationBar(
  selectedIndex: _mobileSelectedIndex,
  onDestinationSelected: (index) {
    setState(() => _mobileSelectedIndex = index);

    if (index == _climatePage) {
      _loadClimateWhenSelected();
    }
  },
  destinations: const [
    NavigationDestination(
      icon: Icon(Icons.home_outlined),
      selectedIcon: Icon(Icons.home),
      label: 'Home',
    ),
    NavigationDestination(
      icon: Icon(Icons.cloud_outlined),
      selectedIcon: Icon(Icons.cloud),
      label: 'Weather',
    ),
    NavigationDestination(
      icon: Icon(Icons.agriculture_outlined),
      selectedIcon: Icon(Icons.agriculture),
      label: 'Crops',
    ),
    NavigationDestination(
      icon: Icon(Icons.grass_outlined),
      selectedIcon: Icon(Icons.grass),
      label: 'Yield',
    ),
    NavigationDestination(
      icon: Icon(Icons.lightbulb_outline),
      selectedIcon: Icon(Icons.lightbulb),
      label: 'Advice',
    ),
    NavigationDestination(
      icon: Icon(Icons.grass_outlined),
      selectedIcon: Icon(Icons.grass),
      label: 'Farms',
    ),
    NavigationDestination(
      icon: Icon(Icons.bar_chart_outlined),
      selectedIcon: Icon(Icons.bar_chart),
      label: 'Records',
    ),
    NavigationDestination(
      icon: Icon(Icons.person_outline_rounded),
      selectedIcon: Icon(Icons.person_rounded),
      label: 'Profile',
    ),
  ],
)
        );
      },
    );
  }

  

Widget _buildMobileNavigationDashboard() {
  return Scaffold(
    backgroundColor: _pageBg,
    appBar: _mobileSelectedIndex == 0
        ? AppBar(
            backgroundColor: _pageBg,
            foregroundColor: _darkGreen,
title: const Text('CropWise'),          )
        : null,
    body: IndexedStack(
      index: _mobileSelectedIndex,
      children: [
        _buildMobileMain(), // 0 - Home
        MobileWeatherSection(
          isActive: _mobileSelectedIndex == 1,
        ), // 1 - Weather
        const MobileProductivitySection(), // 2 - Crop
        const MobileYieldSection(), // 3 - Yield
        DecisionSupportScreen(
          isActive: _mobileSelectedIndex == 4,
        ), // 4 - Advice
        const FarmsScreen(), // 5 - Farms
        const ReportsScreen(), // 6 - Record History
        ProfileScreen(
          onLogout: _logout,
          isActive: _mobileSelectedIndex == 7,
        ), // 7 - Profile
      ],
    ),
    bottomNavigationBar: MobileBottomNavigation(
      entries: const [
        MobileNavEntry(
          label: 'Home',
          icon: Icons.home_outlined,
          selectedIcon: Icons.home,
        ),
        MobileNavEntry(
          label: 'Weather',
          icon: Icons.cloud_outlined,
          selectedIcon: Icons.cloud,
        ),
        MobileNavEntry(
          label: 'Crop',
          icon: Icons.agriculture_outlined,
          selectedIcon: Icons.agriculture,
        ),
        MobileNavEntry(
          label: 'Yield',
          icon: Icons.grass_outlined,
          selectedIcon: Icons.grass,
        ),
        MobileNavEntry(
          label: 'Advice',
          icon: Icons.lightbulb_outline,
          selectedIcon: Icons.lightbulb,
        ),
        MobileNavEntry(
          label: 'Farms',
          icon: Icons.landscape_outlined,
          selectedIcon: Icons.landscape,
        ),
        MobileNavEntry(
          label: 'Record History',
          icon: Icons.history_outlined,
          selectedIcon: Icons.history,
        ),
        MobileNavEntry(
          label: 'Profile',
          icon: Icons.person_outline_rounded,
          selectedIcon: Icons.person_rounded,
        ),
      ],
      selectedIndex: _mobileSelectedIndex,
      compact: true,
      minimumItemWidth: 62,
      onSelected: (index) {
        setState(() => _mobileSelectedIndex = index);

        if (index == 1) {
          _loadClimateWhenSelected();
        }
      },
    ),
  );
}


  // ========================================
  // SIDEBAR
  // ========================================

  Widget _buildSidebar({bool inDrawer = false}) {
    final active = inDrawer
        ? switch (_mobileSelectedIndex) {
            0 => CropWiseDestination.dashboard,
            1 => CropWiseDestination.climate,
            2 => CropWiseDestination.productivity,
            5 => CropWiseDestination.records,
            _ => null,
          }
        : switch (_selectedIndex) {
            _dashboardPage => CropWiseDestination.dashboard,
            _climatePage => CropWiseDestination.climate,
            _productivityPage => CropWiseDestination.productivity,
            _yieldPage => CropWiseDestination.cropYield,
            _recordsPage => CropWiseDestination.records,
            _ => null,
          };
    return CropWiseSidebar(
      inDrawer: inDrawer,
      activeDestination: active,
      onDestinationSelected: (destination) =>
          _selectSidebarDestination(destination, inDrawer: inDrawer),
    );
  }

  // ========================================
  // DESKTOP MAIN
  // ========================================

  Widget _buildDesktopMain() {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: Image.asset(
            'assets/images/dashboard_field.png',
            fit: BoxFit.cover,
            alignment: Alignment.center,
            errorBuilder: (context, error, stackTrace) {
              return Container(color: _pageBg);
            },
          ),
        ),

        Positioned.fill(
          child: Container(
            color: const Color(0x33F1F6F0),
          ),
        ),

        RefreshIndicator(
          onRefresh: store.load,
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(48, 56, 48, 40),
                children: [
                  _buildHeader(large: true),
                  const SizedBox(height: 28),

                  ..._buildStoreSection(),

                  if (store.farms.isNotEmpty)
                    LayoutBuilder(
                      builder: (context, constraints) =>
                          _featureGrid(constraints.maxWidth),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  // ========================================
  // MOBILE MAIN
  // ========================================

  Widget _buildMobileMain() {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: Image.asset(
            'assets/images/dashboard_field.png',
            fit: BoxFit.cover,
            alignment: Alignment.center,
            errorBuilder: (context, error, stackTrace) {
              return Container(color: _pageBg);
            },
          ),
        ),

        Positioned.fill(
          child: Container(
            color: const Color(0x33F1F6F0),
          ),
        ),

        RefreshIndicator(
          onRefresh: store.load,
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: [
                  _buildHeader(large: false),
                  const SizedBox(height: 12),

                  ..._buildStoreSection(),

                  if (store.farms.isNotEmpty)
                    LayoutBuilder(
                      builder: (context, constraints) =>
                          _featureGrid(constraints.maxWidth),
                    ),

                  const SizedBox(height: 8),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  
Widget _featureGrid(double width) {
  final isSmallPhone = width < 360;
  final isPhone = width < 620;

  final columns = isPhone ? 2 : width >= 1050 ? 3 : 2;

  final spacing = isSmallPhone ? 8.0 : isPhone ? 10.0 : 18.0;

  final cardHeight = isPhone
      ? (isSmallPhone ? 118.0 : 132.0)
      : 350.0;

  return GridView.builder(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    itemCount: _cards.length,
    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      crossAxisSpacing: spacing,
      mainAxisSpacing: spacing,
      mainAxisExtent: cardHeight,
    ),
    itemBuilder: (context, index) {
  if (isPhone) {
    return _MobileFeatureTile(
      data: _cards[index],
      onTap: () => _openFeatureCard(_cards[index]),
    );
  }

  return _FeatureCard(
    data: _cards[index],
    height: cardHeight,
    titleSize: 26,
    onTap: () => _openFeatureCard(_cards[index]),
  );
},
  );
}


  // ========================================
  // SHARED HEADER
  // ========================================

  Widget _buildHeader({required bool large}) {
  final name = Session.instance.user?.fullName ?? 'Farmer';

  return Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xEEF5F8EE),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(
        color: const Color(0xFFD5E5D3),
        width: 1,
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x18000000),
          blurRadius: 8,
          offset: Offset(0, 3),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Welcome back, $name!',
          style: TextStyle(
            fontSize: large ? 40 : 26,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF124B30),
            letterSpacing: -0.6,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Here’s an overview of your farm insights and tools.',
          style: TextStyle(
            fontSize: large ? 19 : 14,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF354D3C),
            height: 1.4,
          ),
        ),
      ],
    ),
  );
}
  // ========================================
  // FARM SECTION
  // ========================================

  List<Widget> _buildStoreSection() {
    return [
      if (store.error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: ErrorBanner(
            store.error!,
            onRetry: store.load,
          ),
        ),

      if (store.loading && store.farms.isEmpty)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: CircularProgressIndicator(),
          ),
        )
      else if (store.farms.isEmpty && store.error == null)
        NoFarmNotice(
          onAdd: () => _open(
            const FarmsScreen(openAddDialogOnLoad: true),
          ),
        )
      else if (store.farms.isNotEmpty) ...[
        FarmSelectorBar(store: store),
        const SizedBox(height: 4),

        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => _open(const FarmsScreen()),
            icon: const Icon(Icons.edit_location_alt_outlined),
            label: const Text('Manage farms'),
          ),
        ),

        if (store.selected?.areaHectares == null)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              'Tip: set this farm’s area in Manage farms to unlock yield forecasts.',
              style: TextStyle(color: statusWarn),
            ),
          ),

        const SizedBox(height: 12),
      ],
    ];
  }

  // ========================================
  // FEATURE CARDS
  // ========================================

  static const List<_CardData> _cards = [
    _CardData(
      title: 'Climate\nMonitoring',
      description:
          'Track weather conditions\nand forecasts for smarter\ndecisions.',
      asset: 'assets/images/climate_monitoring.png',
      variant: 0,
      screen: ClimateScreen(),
      mobileIndex: 1,
    ),
    _CardData(
      title: 'Crop Productivity',
      description:
          'Record harvested and sold\nsacks to monitor your farm\nprofit and productivity.',
      asset: 'assets/images/crop_productivity.png',
      variant: 1,
      screen: ProductivityScreen(),
      mobileIndex: 2,
    ),
      _CardData(
      title: 'Crop Yield Prediction',
      description:
          'Predict your crop yield using saved farm climate data.',
      asset: 'assets/images/crop_yield.png',
      variant: 3,
      screen: YieldPredictionScreen(),
      mobileIndex: 3,
    ),
    _CardData(
      title: 'Records History',
      description:
          'View your saved weather, crop productivity, and yield prediction records for easy monitoring.',
      asset:
          'assets/images/weather&crop_productivity_record_history.png',
      variant: 2,
      screen: ReportsScreen(),
      mobileIndex: 6,
    ),
  ];
}

// ========================================
// FEATURE CARD
// ========================================

class _CardData {
  final String title;
  final String description;
  final String asset;
  final int variant;
  final Widget screen;
  final int? mobileIndex;

  const _CardData({
    required this.title,
    required this.description,
    required this.asset,
    required this.variant,
    required this.screen,
    this.mobileIndex,
  });
}

class _FeatureCard extends StatelessWidget {
  final _CardData data;
  final double height;
  final double titleSize;
  final VoidCallback onTap;

  const _FeatureCard({
    required this.data,
    required this.height,
    required this.titleSize,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xE6DCE9D8),
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      elevation: 2,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.asset(
                    data.asset,
                    width: double.infinity,
                    height: height * 0.40,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) {
                      return Container(
                        width: double.infinity,
                        height: height * 0.40,
                        color: const Color(0xFFB5CDAE),
                        child: Icon(
                          data.variant == 0
                              ? Icons.cloud_outlined
                              : data.variant == 1
                                  ? Icons.agriculture
                                  : data.variant == 3
                                      ? Icons.grass
                                      : Icons.history,
                          size: 50,
                          color: const Color(0xFF124B30),
                        ),
                      );
                    },
                  ),
                ),

                const SizedBox(height: 18),

                Text(
                  data.title.replaceAll('\n', ' '),
                  style: TextStyle(
                    fontSize: titleSize,
                    height: 1.15,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF124B30),
                  ),
                ),

                const SizedBox(height: 10),

                Expanded(
                  child: Text(
                    data.description.replaceAll('\n', ' '),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      height: 1.5,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF52745C),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileFeatureTile extends StatelessWidget {
  const _MobileFeatureTile({required this.data, required this.onTap});

  final _CardData data;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = data.variant == 0
        ? Icons.cloud_outlined
        : data.variant == 1
            ? Icons.agriculture_outlined
            : data.variant == 3
                ? Icons.grass_outlined
                : Icons.history_rounded;
    return Material(
      color: const Color(0xE8F5F8EE),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 30, color: _DashboardScreenState._darkGreen),
              const SizedBox(height: 10),
              Text(
                data.title.replaceAll('\n', ' '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF124B30),
                ),
              ),
              const SizedBox(height: 4),
              const Icon(Icons.arrow_forward_rounded, size: 16, color: Color(0xFF52745C)),
            ],
          ),
        ),
      ),
    );
  }
}

// ========================================
// FIELD BACKDROP
// ========================================

class _FieldBackdrop extends StatelessWidget {
  const _FieldBackdrop();

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/images/dashboard_field.png',
      fit: BoxFit.cover,
      alignment: Alignment.bottomCenter,
      width: double.infinity,
      errorBuilder: (context, error, stackTrace) => CustomPaint(
        painter: _FieldPainter(),
        size: Size.infinite,
      ),
    );
  }
}

// ========================================
// FALLBACK PAINTERS
// ========================================

class _HillsPainter extends CustomPainter {
  final int variant;

  _HillsPainter(this.variant);

  void _tree(Canvas canvas, Offset base, double s, Color color) {
    canvas.drawRect(
      Rect.fromCenter(
        center: base.translate(0, -s * 0.15),
        width: s * 0.14,
        height: s * 0.4,
      ),
      Paint()..color = const Color(0xFF6B5B3E),
    );

    canvas.drawCircle(
      base.translate(0, -s * 0.6),
      s * 0.38,
      Paint()..color = color,
    );

    canvas.drawCircle(
      base.translate(-s * 0.25, -s * 0.4),
      s * 0.28,
      Paint()..color = color,
    );

    canvas.drawCircle(
      base.translate(s * 0.25, -s * 0.4),
      s * 0.28,
      Paint()..color = color,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    canvas.drawPath(
      Path()
        ..moveTo(0, h * 0.55)
        ..quadraticBezierTo(w * 0.3, h * 0.15, w * 0.6, h * 0.5)
        ..quadraticBezierTo(w * 0.8, h * 0.28, w, h * 0.48)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close(),
      Paint()..color = const Color(0xFFB5CDAE),
    );

    canvas.drawPath(
      Path()
        ..moveTo(0, h * 0.72)
        ..quadraticBezierTo(w * 0.45, h * 0.4, w, h * 0.68)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close(),
      Paint()..color = const Color(0xFF8DB56F),
    );

    canvas.drawPath(
      Path()
        ..moveTo(0, h * 0.86)
        ..quadraticBezierTo(w * 0.5, h * 0.58, w, h * 0.86)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close(),
      Paint()
        ..color = variant == 0
            ? const Color(0xFF4F8040)
            : const Color(0xFF5E9440),
    );

    switch (variant) {
      case 0:
        _tree(
          canvas,
          Offset(w * 0.12, h * 0.62),
          h * 0.3,
          const Color(0xFF4F8A45),
        );
        _tree(
          canvas,
          Offset(w * 0.2, h * 0.64),
          h * 0.26,
          const Color(0xFF4F8A45),
        );
        break;

      case 1:
        final house = Offset(w * 0.72, h * 0.58);

        canvas.drawRect(
          Rect.fromLTWH(house.dx, house.dy, w * 0.1, h * 0.12),
          Paint()..color = const Color(0xFFC79B5E),
        );

        canvas.drawPath(
          Path()
            ..moveTo(house.dx - w * 0.01, house.dy)
            ..lineTo(house.dx + w * 0.05, house.dy - h * 0.1)
            ..lineTo(house.dx + w * 0.11, house.dy)
            ..close(),
          Paint()..color = const Color(0xFF8B5E34),
        );

        _tree(
          canvas,
          Offset(w * 0.64, h * 0.6),
          h * 0.3,
          const Color(0xFF5E9A48),
        );
        break;

      default:
        _tree(
          canvas,
          Offset(w * 0.82, h * 0.78),
          h * 0.8,
          const Color(0xFF5E9A48),
        );

        final fence = Paint()
          ..color = const Color(0xFFEFE9D8)
          ..strokeWidth = 3;

        canvas.drawLine(
          Offset(w * 0.05, h * 0.84),
          Offset(w * 0.6, h * 0.76),
          fence,
        );

        for (var i = 0; i < 8; i++) {
          final x = w * (0.06 + i * 0.07);

          canvas.drawLine(
            Offset(x, h * (0.85 - i * 0.012)),
            Offset(x, h * (0.76 - i * 0.012)),
            fence,
          );
        }
    }
  }

  @override
  bool shouldRepaint(covariant _HillsPainter oldDelegate) {
    return oldDelegate.variant != variant;
  }
}

class _FieldPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    canvas.drawPath(
      Path()
        ..moveTo(0, h * 0.38)
        ..quadraticBezierTo(w * 0.15, h * 0.05, w * 0.35, h * 0.3)
        ..quadraticBezierTo(w * 0.55, h * 0.1, w * 0.8, h * 0.32)
        ..quadraticBezierTo(w * 0.92, h * 0.2, w, h * 0.3)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close(),
      Paint()..color = const Color(0xFFC3D9BE),
    );

    final bush = Paint()..color = const Color(0xFF6FA255);

    for (var x = 0.0; x < w; x += 26) {
      canvas.drawCircle(
        Offset(x, h * 0.5 + (x % 52 == 0 ? 0 : 6)),
        17,
        bush,
      );
    }

    final fieldTop = h * 0.52;

    canvas.drawRect(
      Rect.fromLTWH(0, fieldTop, w, h - fieldTop),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF7DB04F),
            Color(0xFF4E8A2F),
          ],
        ).createShader(
          Rect.fromLTWH(0, fieldTop, w, h - fieldTop),
        ),
    );

    final line = Paint()
      ..color = const Color(0xFF3E7A28)
      ..strokeWidth = 3;

    final vanish = Offset(w * 0.5, fieldTop);

    for (var i = -12; i <= 12; i++) {
      canvas.drawLine(
        vanish,
        Offset(w * 0.5 + i * (w / 12), h),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FieldPainter oldDelegate) => false;
}
