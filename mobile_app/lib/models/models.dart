import '../core/format.dart';

DateTime? _dateOnly(dynamic value) {
  if (value == null) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(value.toString());
  if (match == null) return null;

  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final parsed = DateTime(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return null;
  }
  return parsed;
}

class User {
  final int id;
  final String fullName;
  final String username;
  final String role;
  final String? email;
  final DateTime? createdAt;

  const User({
    required this.id,
    required this.fullName,
    required this.username,
    required this.role,
    this.email,
    this.createdAt,
  });

  factory User.fromJson(Map<String, dynamic> j) => User(
        id: asInt(j['user_id']) ?? 0,
        fullName: j['full_name']?.toString() ?? '',
        username: j['username']?.toString() ?? '',
        role: j['role']?.toString() ?? 'Farmer',
        email: j['email']?.toString(),
        createdAt: DateTime.tryParse(j['created_at']?.toString() ?? ''),
      );

  Map<String, dynamic> toJson() => {
        'user_id': id,
        'full_name': fullName,
        'username': username,
        'role': role,
        'email': email,
        'created_at': createdAt?.toIso8601String(),
      };
}

class Farm {
  final int id;
  final String code;
  final String name;
  final String location;
  final String status;
  final double? areaHectares;
  final String? city;
  final String cropType;
  final DateTime? plantingDate;

  const Farm({
    required this.id,
    required this.code,
    required this.name,
    required this.location,
    required this.status,
    this.areaHectares,
    this.city,
    this.cropType = 'Rice',
    this.plantingDate,
  });

  factory Farm.fromJson(Map<String, dynamic> j) => Farm(
        id: asInt(j['farm_id']) ?? 0,
        code: j['farm_code']?.toString() ?? '',
        name: j['farm_name']?.toString() ?? '',
        location: j['location']?.toString() ?? '',
        status: j['status']?.toString() ?? 'Active',
        areaHectares: asDouble(j['area_hectares']),
        city: j['city']?.toString(),
        cropType: j['crop_type']?.toString() ?? 'Rice',
        plantingDate: _dateOnly(j['planting_date']),
      );
}
