import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

bool get isCropWiseMobilePlatform => !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

enum CropWiseDestination {
  dashboard,
  climate,
  productivity,
  cropYield,
  records,
  logout,
}

class CropWiseNavigation {
  CropWiseNavigation._();

  static void Function(BuildContext, CropWiseDestination)? onNavigate;

  static void navigate(BuildContext context, CropWiseDestination destination) {
    onNavigate?.call(context, destination);
  }
}

class CropWiseSidebar extends StatelessWidget {
  const CropWiseSidebar({
    super.key,
    required this.onDestinationSelected,
    this.activeDestination,
    this.inDrawer = false,
  });

  final ValueChanged<CropWiseDestination> onDestinationSelected;
  final CropWiseDestination? activeDestination;
  final bool inDrawer;

  static const _sidebar = Color(0xFF0F3D2A);
  static const _active = Color(0xFF3F7B3F);

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _sidebar,
        borderRadius: inDrawer
            ? null
            : const BorderRadius.only(
                topRight: Radius.circular(24),
                bottomRight: Radius.circular(24),
              ),
      ),
      padding: EdgeInsets.fromLTRB(18, inDrawer ? 14 : 24, 18, 24),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 18),
                      child: Text(
                        'CropWise',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                  ),
                  if (inDrawer)
                    Builder(
                      builder: (drawerContext) => IconButton(
                        tooltip: 'Close navigation menu',
                        onPressed: () =>
                            Scaffold.of(drawerContext).closeDrawer(),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 18),
                child: Text(
                  'Smart Climate Insights, Better Crop Decisions',
                  style: TextStyle(color: Color(0xFFCFE0D2), fontSize: 12),
                ),
              ),
              SizedBox(height: inDrawer ? 28 : 56),
              _item('Dashboard', CropWiseDestination.dashboard),
              _item('Climate Monitoring', CropWiseDestination.climate),
              _item('Crop Productivity', CropWiseDestination.productivity),
              _item('Crop Yield', CropWiseDestination.cropYield),
              _item('Records History', CropWiseDestination.records),
              const SizedBox(height: 10),
              _item('Log Out', CropWiseDestination.logout),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(String label, CropWiseDestination destination) {
    final active = activeDestination == destination;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: active ? _active : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onDestinationSelected(destination),
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(
              horizontal: 18,
              vertical: inDrawer ? 14 : 17,
            ),
            child: Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : const Color(0xFFDCEBDD),
                fontSize: 16,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget cropWiseFeatureDrawer(BuildContext context) {
  return Drawer(
    backgroundColor: const Color(0xFF0F3D2A),
    child: CropWiseSidebar(
      inDrawer: true,
      onDestinationSelected: (destination) =>
          CropWiseNavigation.navigate(context, destination),
    ),
  );
}

Widget? cropWiseFeatureDrawerForPlatform(BuildContext context) =>
    isCropWiseMobilePlatform ? null : cropWiseFeatureDrawer(context);
