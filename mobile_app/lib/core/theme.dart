import 'package:flutter/material.dart';

const Color primaryGreen = Color(0xFF247447);
const Color lightGreen = Color(0xFFEAF5ED);

const Color statusGood = Color(0xFF2E7D32);
const Color statusWarn = Color(0xFFEF8F00);
const Color statusBad = Color(0xFFC62828);

/// Color for any status string the API returns.
Color statusColor(String? status) {
  switch ((status ?? '').toUpperCase()) {
    case 'SUITABLE':
    case 'GOOD':
      return statusGood;
    case 'CAUTION':
    case 'BREAK EVEN':
      return statusWarn;
    case 'NOT SUITABLE':
    case 'NOT GOOD':
      return statusBad;
    default:
      return Colors.grey;
  }
}

ThemeData buildTheme() {
  OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: c, width: w),
      );

  return ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: primaryGreen),
    scaffoldBackgroundColor: const Color(0xFFF7FAF7),
    appBarTheme: const AppBarTheme(
      backgroundColor: primaryGreen,
      foregroundColor: Colors.white,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 1,
      titleTextStyle: TextStyle(
        color: Colors.white,
        fontSize: 19,
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 1.5,
      margin: EdgeInsets.zero,
      shadowColor: const Color(0x1A123F24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      backgroundColor: Colors.white,
      indicatorColor: const Color(0xFFDDEFE1),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
            fontSize: 10,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
          )),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
            size: states.contains(WidgetState.selected) ? 23 : 21,
            color: states.contains(WidgetState.selected)
                ? primaryGreen
                : const Color(0xFF64756A),
          )),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: border(const Color(0xFFDCE5DE)),
      enabledBorder: border(const Color(0xFFDCE5DE)),
      focusedBorder: border(primaryGreen, 1.5),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: primaryGreen,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}
